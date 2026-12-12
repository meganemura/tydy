# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # A method that nothing calls, removed with its signature. The rename plan
  # finds every place the name occurs, so a call, a literal in a dispatch,
  # an untyped receiver that might reach it, or another literal that
  # spells the name refuses the delete.
  class Delete < Plan
    # @rbs rename: Rename
    # @rbs source: Source
    # @rbs hierarchy: Hierarchy
    def initialize(rename, source, hierarchy) #: void
      super
      plan
      @blockers = @blockers.uniq
    end

    def removed #: Hash[String, Range[Integer]]
      definition = @def or return {}
      { @def_path => definition.location.start_line..definition.location.end_line }
    end

    private

    def plan #: void
      return unless alone? && plain_places? && find_def
      calls.each { refuse(_1.path, line_of(_1), "a call reaches #{target}", "remove the call first, or inline the method") }
      # A literal that spells the name, such as a route's "desk#greet" or a
      # callback, may still call the method after it is gone.
      @rename.spelled.each { refuse(_1.path, _1.line, _1.reason, "remove what names the method first") }
      return unless blockers.empty?
      span = def_span or return
      edit(@def_path, span[0], span[1], "", "def")
      lines = signature_lines or return
      lines.each do |path, start, stop, _|
        sig = signature_text(path)
        start = line_start(sig, start - 1) while start.positive? && comment_line?(sig, line_start(sig, start - 1), start)
        start -= 1 if start >= 2 && sig.byteslice(start - 2, 2) == "\n\n"
        edit(path, start, stop, "", "signature")
      end
    end
  end
end
