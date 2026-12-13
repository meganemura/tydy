# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # Make a keyword mandatory by supplying its former default only where
  # it was omitted. Even a known keyword cannot rule out a later **hash.
  class RequireKeyword < Plan
    # @rbs @param: Symbol

    # @rbs rename: Rename
    # @rbs source: Source
    # @rbs hierarchy: Hierarchy
    # @rbs param: String
    def initialize(rename, source, hierarchy, param:) #: void
      super(rename, source, hierarchy)
      @param = param.to_sym
      plan
      @blockers = @blockers.uniq
    end

    # @rbs after: Calls
    def differences(after) #: Array[[String, Integer, Integer]]
      compare_calls(after)
    end

    private

    def plan #: void
      return unless parameter_change?
      definition = @def or return
      line = definition.location.start_line
      param = definition.parameters&.keywords&.find { _1.name == @param }
      unless param.is_a?(Prism::OptionalKeywordParameterNode)
        return refuse(@def_path, line, "#{@param} is not an optional keyword", "choose a keyword with a literal default")
      end
      value = literal(param.value)
      unless value && param.location.start_line == param.location.end_line
        return refuse(@def_path, line, "the default of #{@param} may depend on the callee", "use a simple symbol, small integer, boolean or nil on the same line")
      end
      edit(@def_path, param.location.start_offset, param.location.end_offset, "#{@param}:", "def")
      calls.each { supply(_1, value) }
      change_inline_types { required(_1) }
      change_signatures { required(_1) }
    end

    # Move the parameter itself so a nullable type stays nullable.
    # @rbs fn: RBS::Types::Function
    def required(fn) #: RBS::Types::Function?
      param = fn.optional_keywords[@param] or return
      fn.update(required_keywords: fn.required_keywords.merge(@param => param),
                optional_keywords: fn.optional_keywords.reject { |name, _| name == @param })
    end

    # @rbs found: Rename::Edit
    # @rbs value: String
    def supply(found, value) #: void
      path = found.path
      line = line_of(found)
      node = call_at(found)
      args = Array(node&.arguments&.arguments)
      if !node || node.block.is_a?(Prism::BlockArgumentNode) || args.any? { _1.is_a?(Prism::SplatNode) || _1.is_a?(Prism::ForwardingArgumentsNode) }
        return refuse(path, line, "the call forwards arguments or a block", "pass the arguments explicitly")
      end
      last = args.empty? ? nil : args.fetch(-1)
      if last.is_a?(Prism::KeywordHashNode)
        names = last.elements.map do |element|
          key = element.key if element.is_a?(Prism::AssocNode)
          return refuse(path, line, "** or a dynamic key may supply #{@param}", "spell out the keywords, including #{@param}:") unless key.is_a?(Prism::SymbolNode)
          key.unescaped
        end
        return if names.include?(@param.to_s)
      end
      label = "#{@param}: #{value}"
      if last
        at = last.location.end_offset
        edit(path, at, at, ", #{label}", "call")
      elsif (open = node.opening_loc)
        edit(path, open.end_offset, open.end_offset, label, "call")
      elsif (message = node.message_loc)
        edit(path, message.end_offset, message.end_offset, "(#{label})", "call")
      else
        refuse(path, line, "the call has no method name", "use a named method call")
      end
    end
  end
end
