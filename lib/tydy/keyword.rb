# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # The last required positional parameter turned into a required keyword
  # of the same name: `def record(score, person)` becomes
  # `def record(score, person:)`, and `record(s, p)` becomes
  # `record(s, person: p)`. The body reads the same local. A call whose
  # argument there is a hash without braces refuses it, because Ruby reads
  # that hash as the keywords.
  class Keyword < Plan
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
      params = definition.parameters or return
      line = definition.location.start_line
      unless index == params.requireds.size - 1 && params.optionals.empty? && params.rest.nil? && params.posts.empty?
        return refuse(@def_path, line, "#{@param} is not the last positional parameter", "turn the ones after it into keywords first")
      end
      if params.keyword_rest.is_a?(Prism::NoKeywordsParameterNode)
        return refuse(@def_path, line, "the def says **nil")
      end
      if reads_super?
        return refuse(@def_path, line, "a bare super passes #{@param} on as it came")
      end
      node = params.requireds.fetch(index)
      edit(@def_path, node.location.end_offset, node.location.end_offset, ":", "def")
      calls.each { label(_1, index) }
      change_inline_types { |fn| to_keyword(fn, index) }
      change_signatures { |fn| to_keyword(fn, index) }
    end

    def reads_super? #: bool
      definition = @def or return false
      found = false
      stack = [definition.body] #: Array[Prism::Node?]
      while (node = stack.pop)
        found = true if node.is_a?(Prism::ForwardingSuperNode)
        node.compact_child_nodes.each { stack << _1 }
      end
      found
    end

    # @rbs fn: RBS::Types::Function
    # @rbs index: Integer
    def to_keyword(fn, index) #: RBS::Types::Function?
      return unless fn.required_positionals.size == index + 1 && fn.optional_positionals.empty? && fn.rest_positionals.nil? && fn.trailing_positionals.empty?
      param = fn.required_positionals.fetch(index)
      keyword = RBS::Types::Function::Param.new(type: param.type, name: nil, location: nil)
      fn.update(required_positionals: fn.required_positionals.first(index),
                required_keywords: { @param.to_sym => keyword }.merge(fn.required_keywords))
    end

    # @rbs found: Rename::Edit
    # @rbs index: Integer
    def label(found, index) #: void
      call = call_at(found) or return refuse(found.path, line_of(found), "the call is not a plain call")
      line = call.location.start_line
      args = call.arguments&.arguments || []
      return refuse(found.path, line, "a splat may hold #{@param}") if args.any? { _1.is_a?(Prism::SplatNode) || _1.is_a?(Prism::ForwardingArgumentsNode) }
      return refuse(found.path, line, "the call passes no argument for #{@param}") if index >= args.size
      arg = args.fetch(index)
      return refuse(found.path, line, "the argument for #{@param} is a hash without braces, which Ruby reads as keywords") if arg.is_a?(Prism::KeywordHashNode)
      edit(found.path, arg.location.start_offset, arg.location.start_offset, "#{@param}: ", "call")
    end
  end
end
