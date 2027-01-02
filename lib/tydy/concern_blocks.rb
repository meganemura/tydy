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
  # another body keeps the refusal. It reads no library's body, and takes for
  # granted that no gem puts another body ahead of Active Support's.
  class ConcernBlocks
    # @rbs @source: Source
    # @rbs @calls: Calls
    # @rbs @bodies: ReplacedBodies

    LIBRARY = "::ActiveSupport::Concern#class_methods" #: String
    # The methods between the block and the statement. Another body of either
    # may keep the value.
    NAMES = %w[class_methods module_eval].freeze #: Array[String]
    # A use of the library's module may open it, and a trace sees what each
    # method and block returns.
    CONSTANTS = %w[Concern TracePoint].freeze #: Array[String]

    # @rbs source: Source
    # @rbs calls: Calls
    def initialize(source, calls) #: void
      @source = source
      @calls = calls
      @bodies = ReplacedBodies.new(source, NAMES, constants: CONSTANTS, extended: "ActiveSupport::Concern")
    end

    # @rbs path: String
    # @rbs node: Prism::CallNode
    def dropped?(path, node) #: bool
      reached = @calls.named("class_methods").select do |call|
        call.path == path && @source.offset(path, call.line, call.column) == node.location.start_offset
      end
      reached.any? && reached.all? { _1.kind == "typed" && _1.decls == [LIBRARY] } && !@bodies.any?
    end
  end
end
