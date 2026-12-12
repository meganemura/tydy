# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # A required positional parameter that the body never reads, removed from
  # the def, from every call, and from the signatures. An argument that may
  # do something when it runs refuses it: dropping it would drop that too.
  class Drop < Plan
    # @rbs @param: String

    # @rbs rename: Rename
    # @rbs source: Source
    # @rbs hierarchy: Hierarchy
    # @rbs param: String
    def initialize(rename, source, hierarchy, param:) #: void
      super(rename, source, hierarchy)
      @param = param
      plan
      @blockers = @blockers.uniq
    end

    private

    def plan #: void
      return unless alone? && plain_places? && find_def
      definition = @def or return
      index = required_index(@param) or return
      if reads?(@param)
        return refuse(@def_path, definition.location.start_line, "the body reads #{@param}, or passes it on with super or binding")
      end
      span = params_without(@param) or return
      edit(@def_path, span[0], span[1], span[2], "def")
      calls.each { drop_argument(_1, index) }
      change_inline_types { without(_1, index) }
      drop_rbs_comment
      change_signatures { without(_1, index) }
    end

    # @rbs fn: RBS::Types::Function
    # @rbs index: Integer
    def without(fn, index) #: RBS::Types::Function?
      return unless fn.required_positionals.size > index
      fn.update(required_positionals: fn.required_positionals.reject.with_index { |_, i| i == index })
    end

    # The `# @rbs PARAM:` line among the comments right above the def.
    def drop_rbs_comment #: void
      definition = @def or return
      text = @source.text(@def_path)
      stop = line_start(text, definition.location.start_offset)
      from = stop
      from = line_start(text, from - 1) while from.positive? && comment_line?(text, line_start(text, from - 1), from)
      while from < stop
        to = line_end(text, from)
        edit(@def_path, from, to, "", "signature") if text.byteslice(from, to - from).to_s.match?(/\A\s*# @rbs #{Regexp.escape(@param)}:/)
        from = to
      end
    end

    # @rbs found: Rename::Edit
    # @rbs index: Integer
    def drop_argument(found, index) #: void
      call = call_at(found) or return refuse(found.path, line_of(found), "the call is not a plain call")
      line = call.location.start_line
      args = call.arguments&.arguments || []
      return refuse(found.path, line, "a splat may hold #{@param}") if args.any? { _1.is_a?(Prism::SplatNode) }
      arg = args[index]
      return refuse(found.path, line, "the call passes no argument for #{@param}") unless arg && !arg.is_a?(Prism::KeywordHashNode)
      return refuse(found.path, line, "the argument for #{@param} may do something when it runs", "set it to a local variable first") unless Source.simple_node?(arg, PLAIN)
      kept = args.reject.with_index { |_, i| i == index }
      if kept.empty?
        open = call.opening_loc
        close = call.closing_loc
        if open && close
          edit(found.path, open.start_offset, close.end_offset, "", "call")
        else
          edit(found.path, call.message_loc&.end_offset || arg.location.start_offset, arg.location.end_offset, "", "call")
        end
      else
        edit(found.path, args.first.location.start_offset, args.last.location.end_offset, kept.map(&:slice).join(", "), "call")
      end
    end
  end
end
