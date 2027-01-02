# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # Whether the value of a `class_methods` block goes nowhere. The block of
  # ActiveSupport::Concern#class_methods returns its last statement to that
  # method, which returns it to the caller and keeps it nowhere. So where the
  # call is a statement, nobody reads the name that a def in last place gives.
  # A project can write a `class_methods` of its own, or put one ahead of the
  # library's, and keep the value. The checker names the signature that a call
  # reaches and not the body that runs, so a text that may give the name
  # another body keeps the refusal. It reads no library's body.
  class ConcernBlocks
    # @rbs @source: Source
    # @rbs @calls: Calls
    # @rbs @replaced: bool?

    LIBRARY = "::ActiveSupport::Concern#class_methods" #: String
    # The methods between the block and the statement. Another body of either
    # may keep the value.
    NAMES = %w[class_methods module_eval].freeze #: Array[String]
    # What gives a method a name that the text may not spell.
    DEFINERS = %i[define_method define_singleton_method alias_method].freeze #: Array[Symbol]

    # @rbs source: Source
    # @rbs calls: Calls
    def initialize(source, calls) #: void
      @source = source
      @calls = calls
    end

    # @rbs path: String
    # @rbs node: Prism::CallNode
    def dropped?(path, node) #: bool
      reached = @calls.named("class_methods").select do |call|
        call.path == path && @source.offset(path, call.line, call.column) == node.location.start_offset
      end
      reached.any? && reached.all? { _1.kind == "typed" && _1.decls == [LIBRARY] } && !replaced?
    end

    private

    # Whether a text of the project may give either method another body.
    def replaced? #: bool
      replaced = @replaced
      return replaced unless replaced.nil?
      @replaced = @source.ruby_paths.any? { replaces?(@source.tree(_1).value) }
    end

    # @rbs node: Prism::Node
    def replaces?(node) #: bool
      found =
        case node
        when Prism::DefNode then NAMES.include?(node.name.to_s)
        when Prism::SymbolNode, Prism::StringNode then spelled?(node.unescaped)
        when Prism::InterpolatedStringNode, Prism::InterpolatedSymbolNode
          # Ruby joins adjacent literals into one name.
          spelled?(node.parts.map { _1.is_a?(Prism::StringNode) ? _1.unescaped : "\0" }.join)
        when Prism::ConstantReadNode, Prism::ConstantPathNode then node.name == :Concern
        when Prism::CallNode
          name = node.arguments&.arguments&.first
          DEFINERS.include?(node.name) && !name.is_a?(Prism::SymbolNode) && !name.is_a?(Prism::StringNode)
        else false
        end
      found || parts(node).any? { replaces?(_1) }
    end

    # `extend ActiveSupport::Concern` is the one use that leaves the module
    # as it is. Any other may open it or hand it on, so its name counts there.
    # @rbs node: Prism::Node
    def parts(node) #: Array[Prism::Node]
      return node.compact_child_nodes unless node.is_a?(Prism::CallNode) && node.name == :extend
      extended = Array(node.arguments&.arguments).reject { _1.slice.delete_prefix("::") == "ActiveSupport::Concern" }
      [node.receiver, *extended, node.block].compact
    end

    # @rbs text: String
    def spelled?(text) #: bool
      text == "Concern" || text.include?("ActiveSupport::Concern") || NAMES.any? { text.include?(_1) }
    end
  end
end
