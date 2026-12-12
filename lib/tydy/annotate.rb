# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # The return type a signature leaves `untyped`, written as the type Steep
  # infers from the body. After the write Steep checks the body against it,
  # and every caller sees it, so a type that is too narrow for the body or
  # for a caller brings a diagnostic and the write is put back.
  class Annotate < Plan
    # @rbs @types: SteepCalls

    attr_reader :type #: String

    # @rbs rename: Rename
    # @rbs source: Source
    # @rbs hierarchy: Hierarchy
    # @rbs types: SteepCalls
    def initialize(rename, source, hierarchy, types:) #: void
      super(rename, source, hierarchy)
      @types = types
      @type = ""
      plan
      @blockers = @blockers.uniq
    end

    private

    def plan #: void
      return unless alone? && find_def
      definition = @def or return
      line = definition.location.start_line
      text = @types.returns_of(@def_path, definition.location.start_offset, definition.location.end_offset)
      return refuse(@def_path, line, "Steep did not type the body of #{target}") unless text
      return refuse(@def_path, line, "Steep infers #{text}, which holds untyped", "type what the body calls first") if text.include?("untyped")
      parsed = begin
        RBS::Parser.parse_type(text, require_eof: true)
      rescue RBS::ParsingError
        nil
      end
      return refuse(@def_path, line, "Steep's type #{text} is not RBS") unless parsed
      @type = text
      returns = ->(fn) { fn.return_type.is_a?(RBS::Types::Bases::Any) ? fn.update(return_type: parsed) : nil }
      change_inline_types(&returns)
      ok = change_signatures(&returns)
      return unless ok
      if edits.none? { _1.why == "signature" }
        refuse(@def_path, line, "no signature of #{target} returns untyped")
      end
    end
  end
end
