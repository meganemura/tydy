# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # The argument goes away as in Drop, but its binding stays. A local
  # assignment before the first statement also keeps shadowing in blocks.
  class InlineParam < Drop
    # @rbs after: Calls
    def differences(after) #: Array[[String, Integer, Integer]]
      compare_calls(after)
    end

    private

    def plan #: void
      return unless parameter_change?
      definition = @def or return
      line = definition.location.start_line
      index = required_index(@param) or return
      params = definition.parameters or return
      body = definition.body
      close = definition.rparen_loc
      unless body.is_a?(Prism::StatementsNode) && close && close.end_line == line && body.location.start_line > line
        return refuse(@def_path, line, "the body has no separate first statement", "put the parameters on one line and the body on the next")
      end
      if params.optionals.any? || params.keywords.any? { _1.is_a?(Prism::OptionalKeywordParameterNode) }
        return refuse(@def_path, line, "a default may read #{@param} before the assignment", "make the other parameters required first")
      end
      first = body.location.start_offset
      start = line_start(@source.text(@def_path), first)
      indent = @source.text(@def_path).byteslice(start, first - start).to_s
      return refuse(@def_path, line, "the first statement shares a line", "put the first statement on its own line") unless indent.strip.empty?
      span = params_without(@param) or return
      value = common_value(index) or return
      edit(@def_path, span[0], span[1], span[2], "def")
      edit(@def_path, start, start, "#{indent}#{@param} = #{value}\n", "local")
      change_inline_types { without(_1, index) }
      drop_rbs_comment
      change_signatures do |fn|
        if fn.required_positionals[index]&.type.is_a?(RBS::Types::Bases::Any)
          refuse(@def_path, line, "#{@param} is untyped", "give it a concrete parameter type first")
        else
          without(fn, index)
        end
      end
    end

    # Remove only the literal and an adjacent comma. Rebuilding the whole
    # argument list would overwrite edits to nested calls.
    # @rbs index: Integer
    def common_value(index) #: String?
      first = nil #: String?
      place = ""
      calls.each do |found|
        path = found.path
        line = line_of(found)
        call = call_at(found)
        args = Array(call&.arguments&.arguments)
        arg = args.fetch(index, nil)
        unless call && arg && args.none? { _1.is_a?(Prism::SplatNode) || _1.is_a?(Prism::ForwardingArgumentsNode) }
          return refuse(path, line, "the call may forward #{@param}", "pass each argument explicitly")
        end
        value = literal(arg)
        return refuse(path, line, "#{@param} is not a fixed literal", "pass the same symbol, small integer, boolean or nil at every call") unless value
        if first && value != first
          return refuse(path, line, "#{place} passes #{first}, #{path}:#{line} passes #{value}", "keep #{@param} as a parameter")
        end
        place = "#{path}:#{line}"
        first = value
        from = arg.location.start_offset
        to = arg.location.end_offset
        if (following = args.fetch(index + 1, nil))
          to = following.location.start_offset
        elsif index.positive?
          from = args.fetch(index - 1).location.end_offset
        elsif (close = call.closing_loc)
          to = close.start_offset
        end
        removed = @source.text(path).byteslice(from, to - from).to_s
        unless removed.sub(value, "").match?(/\A[ \t]*,?[ \t]*\z/)
          return refuse(path, line, "a comment or newline separates the arguments", "put the arguments together on one line")
        end
        edit(path, from, to, "", "call")
      end
      first
    end
  end
end
