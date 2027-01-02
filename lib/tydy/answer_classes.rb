# frozen_string_literal: true
# rbs_inline: enabled

require "set"
require "prism"
require_relative "replaced_bodies"

module Tydy
  # Whether the project leaves alone what Rails parses an answer with and what
  # holds the parsed data: the session of a test gives the response, an encoder
  # calls JSON.parse, and the hashes it gives become ones with indifferent
  # access. AnswerKeys asks it, since a hash with a default of the project's
  # own, or a session of its own, runs code with the key that a test reads.
  #
  # It asks of the classes and not of the ways to change one: each place that
  # names such a class must be one of the uses listed here, and any other, such
  # as opening it or handing it on, counts as a change. What a module may bring
  # to the tests is asked by the name of the method.
  class AnswerClasses
    # @rbs @source: Source

    CLASSES = %w[JSON Hash HashWithIndifferentAccess RequestEncoder TestResponse Integration IntegrationTest String Symbol].to_set.freeze #: Set[String]
    # What a call on one of them may be.
    CALLS = %i[new parse generate pretty_generate ===].to_set.freeze #: Set[Symbol]
    # The constants below JSON that parse nothing: JSON.parse asks its parser, so
    # every other one may hold what gives the answer.
    ERRORS = %i[JSONError ParserError NestingError GeneratorError].to_set.freeze #: Set[Symbol]
    ASKS = %i[is_a? kind_of? instance_of? assert_kind_of assert_instance_of all? any? none? grep].to_set.freeze #: Set[Symbol]
    # What the tests, or an object they answer for, must not have of their own.
    METHODS = %w[integration_session create_session method_missing default convert_key parse].freeze #: Array[String]
    TESTS = /Test|Case|Spec/ #: Regexp

    # @rbs source: Source
    def initialize(source) = @source = source #: void

    def untouched? #: bool
      @source.ruby_paths.none? { |path| touched?(@source.tree(path).value) } && !ReplacedBodies.new(@source, METHODS, literals: false).any?
    end

    private

    # @rbs tree: Prism::Node
    def touched?(tree) #: bool
      waiting = [[tree, []]] #: Array[[Prism::Node, Array[Prism::Node]]]
      while (node, above = waiting.shift)
        return true if touches?(node, above)
        around = [*above, node]
        waiting.concat(node.compact_child_nodes.map { [_1, around] })
      end
      false
    end

    # @rbs node: Prism::Node
    # @rbs above: Array[Prism::Node]
    def touches?(node, above) #: bool
      case node
      when Prism::ConstantReadNode, Prism::ConstantPathNode, Prism::ConstantWriteNode, Prism::ConstantTargetNode, Prism::ConstantPathTargetNode
        CLASSES.include?(node.name.to_s) && !used?(node, above)
      when Prism::StringNode, Prism::SymbolNode
        text = node.unescaped.scrub
        CLASSES.include?(text.split("::").last.to_s) && text.match?(/\A(?:::)?[A-Z]\w*(?:::[A-Z]\w*)*\z/) && !label?(above)
      when Prism::DefNode then METHODS.include?(node.name.to_s) && tested?(above)
      when Prism::AliasMethodNode then METHODS.include?(node.new_name.slice.delete_prefix(":"))
      when Prism::CallNode
        (ReplacedBodies::DEFINERS.include?(node.name.to_s) || node.name.start_with?("attr_")) && spelled?(node.arguments) ||
          # A variable of a test by a name that the text makes may be its session.
          (node.name == :instance_variable_set && !node.arguments&.arguments&.first.is_a?(Prism::SymbolNode) && !node.arguments&.arguments&.first.is_a?(Prism::StringNode) && tested?(above))
      else false
      end
    end

    # Whether a literal of the arguments is the name of one of the methods.
    # @rbs arguments: Prism::ArgumentsNode?
    def spelled?(arguments) #: bool
      waiting = [arguments].compact #: Array[Prism::Node]
      while (node = waiting.shift)
        return true if (node.is_a?(Prism::SymbolNode) || node.is_a?(Prism::StringNode)) && METHODS.include?(node.unescaped.scrub)
        waiting.concat(node.compact_child_nodes)
      end
      false
    end

    # Whether a string with the name of such a class stands where a person
    # reads it: the title of a test.
    # @rbs above: Array[Prism::Node]
    def label?(above) #: bool
      call = above[-2]
      call.is_a?(Prism::CallNode) && call.name == :test && call.receiver.nil?
    end

    # Whether the place only asks the class something that changes nothing.
    # @rbs node: Prism::Node
    # @rbs above: Array[Prism::Node]
    def used?(node, above) #: bool
      case around = above.last
      when Prism::CallNode then around.receiver.equal?(node) && CALLS.include?(around.name)
      when Prism::ConstantPathNode then node.slice.delete_prefix("::") == "JSON" && ERRORS.include?(around.name)
      when Prism::ClassNode then around.superclass.equal?(node)
      when Prism::WhenNode then around.conditions.any? { _1.equal?(node) }
      when Prism::ArgumentsNode
        call = above[-2]
        call.is_a?(Prism::CallNode) && ASKS.include?(call.name)
      when Prism::AssocNode
        call = above[-4]
        call.is_a?(Prism::CallNode) && call.name == :serialize && around.value.equal?(node)
      else false
      end
    end

    # Whether the code may stand in a test or in what one of the classes holds:
    # anywhere but in a class with no name of a test, or in a module that such
    # classes alone include.
    # @rbs above: Array[Prism::Node]
    def tested?(above) #: bool
      around = above.reverse.find { _1.is_a?(Prism::ClassNode) || _1.is_a?(Prism::ModuleNode) || (_1.is_a?(Prism::SingletonClassNode) && !_1.expression.is_a?(Prism::SelfNode)) }
      case around
      when Prism::ClassNode then testing?(around)
      when Prism::ModuleNode then !apart?(around.name.to_s)
      else true
      end
    end

    # @rbs node: Prism::ClassNode
    def testing?(node) = "#{node.constant_path.slice} #{node.superclass&.slice}".match?(TESTS) || CLASSES.include?(node.name.to_s) #: bool

    # Whether every place that names a module opens it, or includes it in the
    # body of a class that is no test.
    # @rbs name: String
    def apart?(name) #: bool
      @source.ruby_paths.all? do |path|
        next true unless @source.text(path).include?(name)
        waiting = [[@source.tree(path).value, []]] #: Array[[Prism::Node, Array[Prism::Node]]]
        placed = true #: bool
        while placed && (node, above = waiting.shift)
          placed = placed?(node, above) if (node.is_a?(Prism::ConstantReadNode) || node.is_a?(Prism::ConstantPathNode)) && node.name.to_s == name
          placed = false if (node.is_a?(Prism::StringNode) || node.is_a?(Prism::SymbolNode)) && node.unescaped.scrub.match?(/(?<!\w)#{Regexp.escape(name)}(?!\w)/)
          around = [*above, node]
          waiting.concat(node.compact_child_nodes.map { [_1, around] })
        end
        placed
      end
    end

    # @rbs node: Prism::Node
    # @rbs above: Array[Prism::Node]
    def placed?(node, above) #: bool
      direct = above.last
      return direct.constant_path.equal?(node) if direct.is_a?(Prism::ModuleNode)
      call, body, holder = above[-2], above[-3], above[-4]
      direct.is_a?(Prism::ArgumentsNode) && call.is_a?(Prism::CallNode) && call.name == :include && call.receiver.nil? &&
        body.is_a?(Prism::StatementsNode) && holder.is_a?(Prism::ClassNode) && !testing?(holder)
    end
  end
end
