# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # Which reads of an exception give the same under the old name and the new
  # one, of whatever class the exception is: a NoMethodError differs in its
  # text and its `name` alone. ExceptionReaders asks it about a local that
  # holds one.
  #
  # It is an allowlist of forms, each with the whole use of the value around
  # the read, and each stands only where the project gives the method that it
  # calls no body of its own.
  class ExceptionUses
    # @rbs @texts: ^() -> Array[Prism::Node]
    # @rbs @made: ^(String) -> bool
    # @rbs @own: Hash[Symbol, bool]
    # @rbs @own_errors: bool?

    # The assertions that ask an object for its class, with the place of the
    # object. The text of a failure may hold the exception, and the test
    # fails either way.
    KINDS = { assert_kind_of: 1, assert_instance_of: 1, assert_not_kind_of: 1, assert_not_instance_of: 1, refute_kind_of: 1, refute_instance_of: 1,
              assert_not_nil: 0, refute_nil: 0 }.freeze #: Hash[Symbol, Integer]
    # The classes of a NoMethodError, where the project may give `class` or
    # `message` a body of its own.
    ERRORS = %w[NoMethodError NameError StandardError Exception].freeze #: Array[String]
    MIXERS = %i[prepend include extend class_eval module_eval instance_eval class_exec module_exec instance_exec define_method define_singleton_method
      alias_method singleton_class instance_variable_set const_set].freeze #: Array[Symbol]
    SENDS = %i[send public_send __send__].freeze #: Array[Symbol]

    # Whether every read of a local in a tree fits, given the nodes around it
    # from the outermost in, the read last. A write of it under another
    # operator gives the old value, so none does then.
    # @rbs scope: Prism::Node
    # @rbs name: Symbol
    # @rbs &block: (Array[Prism::Node]) -> untyped
    def self.each(scope, name, &block) #: bool
      walk = lambda do |node, around|
        inner = [*around, node]
        case node
        when Prism::LocalVariableReadNode then next !!block.call(inner) if node.name == name
        when Prism::LocalVariableOrWriteNode, Prism::LocalVariableAndWriteNode, Prism::LocalVariableOperatorWriteNode then next false if node.name == name
        end
        node.compact_child_nodes.all? { walk.call(_1, inner) }
      end
      walk.call(scope, [])
    end

    # The body that a local of a node in it belongs to.
    # @rbs parents: Array[Prism::Node]
    def self.scope(parents) #: Prism::Node?
      parents.reverse.find { _1.is_a?(Prism::DefNode) || _1.is_a?(Prism::ClassNode) || _1.is_a?(Prism::ModuleNode) || _1.is_a?(Prism::SingletonClassNode) || _1.is_a?(Prism::ProgramNode) }
    end

    # The name of a constant written from the top, or nil for another node.
    # @rbs node: Prism::Node?
    def self.constant(node) #: String?
      node.slice.delete_prefix("::") if node.is_a?(Prism::ConstantReadNode) || node.is_a?(Prism::ConstantPathNode)
    end

    # Whether the call may put code into one of the classes or modules.
    # @rbs node: Prism::CallNode
    # @rbs owners: Array[String]
    def self.mixes?(node, owners) #: bool
      return false if (owners & constant(node.receiver).to_s.split("::")).empty?
      return MIXERS.include?(node.name) unless SENDS.include?(node.name)
      sent = node.arguments&.arguments&.first
      !sent.is_a?(Prism::SymbolNode) || MIXERS.include?(sent.unescaped.to_sym)
    end

    # Whether the literal is in the text of a NoMethodError under both names
    # or under none. The text holds the name between quotes, or after two
    # spaces at the end of a line, and a name holds no such character as this
    # literal does.
    # @rbs node: Prism::Node?
    def self.apart_from_names?(node) #: bool
      return false unless node.is_a?(Prism::StringNode) || node.is_a?(Prism::RegularExpressionNode)
      text = node.unescaped
      text.valid_encoding? && text.match?(/[ :#.,()"]/) && !text.match?(/['`\n\r]|  /)
    end

    # @rbs made: ^(String) -> bool -- whether code that runs may give a method of a name
    # @rbs &texts: () -> Array[Prism::Node] -- every node of the project's Ruby and of its templates
    def initialize(made, &texts) #: void
      @made = made
      @texts = texts
      @own = {}
      @own_errors = nil
    end

    # Whether a read, given the nodes around it, tells no name.
    # @rbs around: Array[Prism::Node]
    def same?(around) #: bool
      return false if own_errors?
      read = around.last
      asked = around[-2]
      if asked.is_a?(Prism::CallNode) && asked.receiver.equal?(read) && asked.arguments.nil? && asked.block.nil?
        return asked.name == :class || (asked.name == :message && same_text?(asked, around[0...-2].to_a))
      end
      # An argument: `raise error` raises it again, as a bare `raise` does.
      call = around[-3]
      return false unless asked.is_a?(Prism::ArgumentsNode) && call.is_a?(Prism::CallNode) && call.receiver.nil? && call.block.nil?
      given = asked.arguments
      return given.one? && !own?(:raise) if call.name == :raise
      at = KINDS[call.name]
      !at.nil? && given[at].equal?(read) && given.size == at + 1 && !own?(call.name)
    end

    # Whether the project may change what a NoMethodError says of itself.
    def own_errors? #: bool
      known = @own_errors
      return known unless known.nil?
      @own_errors = @texts.call.any? do |node|
        case node
        when Prism::ClassNode then ERRORS.include?(ExceptionUses.constant(node.constant_path)) || opens_string?(node)
        when Prism::DefNode then node.name == :class || ERRORS.include?(ExceptionUses.constant(node.receiver))
        when Prism::SingletonClassNode then ERRORS.include?(ExceptionUses.constant(node.expression))
        when Prism::CallNode then ExceptionUses.mixes?(node, [*ERRORS, "String"])
        else false
        end
      end
    end

    # Whether the project may write a method of the name: by a def, by a call
    # that takes the name, or in a way that the caller knows.
    # @rbs name: Symbol
    def own?(name) #: bool
      @own.fetch(name) do
        @own[name] = @made.call(name.to_s) || @texts.call.any? do |node|
          case node
          when Prism::DefNode then node.name == name
          when Prism::AliasMethodNode then named?(node.new_name, name)
          # An attribute is given a value, as `config.disallowed = :raise` is.
          when Prism::CallNode then !node.attribute_write? && node.arguments&.arguments.to_a.any? { named?(_1, name) }
          else false
          end
        end
      end
    end

    private

    # @rbs node: Prism::Node
    # @rbs name: Symbol
    def named?(node, name) = (node.is_a?(Prism::SymbolNode) || node.is_a?(Prism::StringNode)) && node.unescaped == name.to_s #: bool

    # @rbs node: Prism::ClassNode
    def opens_string?(node) #: bool
      ExceptionUses.constant(node.constant_path) == "String" && node.slice.include?("include?")
    end

    # Whether the message is only asked for a literal that no name is in.
    # @rbs message: Prism::Node
    # @rbs around: Array[Prism::Node]
    def same_text?(message, around) #: bool
      outer = around.last
      if outer.is_a?(Prism::CallNode) && outer.receiver.equal?(message)
        given = outer.arguments&.arguments.to_a
        return outer.name == :include? && outer.block.nil? && given.one? && ExceptionUses.apart_from_names?(given.first)
      end
      call = around[-2]
      return false unless outer.is_a?(Prism::ArgumentsNode) && call.is_a?(Prism::CallNode) && call.receiver.nil? && call.name == :assert_includes && call.block.nil?
      given = outer.arguments
      given.size == 2 && given.first.equal?(message) && ExceptionUses.apart_from_names?(given[1]) && !own?(:assert_includes)
    end
  end
end
