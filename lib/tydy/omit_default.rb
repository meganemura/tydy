# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # Remove only arguments equal to the Ruby default. The signature tells
  # us whether callers may omit the keyword, never what value they get.
  class OmitDefault < Plan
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

    def assumptions #: Array[Rename::Assumption]
      definition = @def
      return super unless definition && ok?
      super + [Rename::Assumption.new(path: @def_path, line: definition.location.start_line,
        reason: "no external subclass overrides #{target} and edited calls should follow future changes to the default of #{@param}")]
    end

    # @rbs after: Calls
    def differences(after) #: Array[[String, Integer, Integer]]
      compare_calls(after)
    end

    private

    def plan #: void
      return unless ok? && alone? && plain_places? && find_def
      definition = @def or return
      line = definition.location.start_line
      param = definition.parameters&.keywords&.find { _1.name == @param }
      unless param.is_a?(Prism::OptionalKeywordParameterNode)
        return refuse(@def_path, line, "#{@param} is not an optional keyword", "choose a keyword with a default in the def")
      end
      value = literal(param.value)
      unless value
        return refuse(@def_path, line, "#{@param} has no simple literal default", "choose a simple symbol, small integer, boolean or nil")
      end
      return unless optional_signature?(line) && no_override?
      calls.each { omit(_1, param.value) }
      if ok? && edits.empty?
        refuse(@def_path, line, "no direct call passes #{@param}: #{value}", "choose a keyword for which a call repeats the default")
      end
    end

    # A subclass can override the method in Ruby while inheriting the
    # signature. A call typed to the parent can run that other default.
    def no_override? #: bool?
      @source.ruby_paths.each do |path|
        @source.each_visit(path) do |visit|
          node = visit.node
          next unless node.is_a?(Prism::DefNode) && node.name.to_s == target.name && visit.owner != target.owner
          next unless (visit.singleton || node.receiver ? :singleton : :instance) == target.kind
          next if @hierarchy.env.class_decls.key?(RBS::TypeName.parse(visit.owner)) &&
            !@hierarchy.under?(visit.owner, target.owner) && !@hierarchy.under?(target.owner, visit.owner)
          return refuse(path, node.location.start_line, "#{visit.owner} may override #{target} with another default", "choose a method without overrides and declare each class in RBS")
        end
      end
      true
    end

    # @rbs line: Integer
    def optional_signature?(line) #: bool?
      signatures = @rename.edits.select { _1.why == "signature" }
      unless signatures.size == 1
        return refuse(@def_path, line, "expected one signature for #{target}", "declare the method once in RBS")
      end
      sig = signatures.fetch(0)
      member = member_at(sig.path, sig.from)
      unless member && member.overloads.size == 1 && !member.overloading?
        return refuse(sig.path, line_of(sig), "expected one overload for #{target}", "choose a method with a single signature")
      end
      fn = member.overloads.fetch(0).method_type.type
      unless fn.is_a?(RBS::Types::Function) && fn.optional_keywords.key?(@param)
        return refuse(sig.path, line_of(sig), "RBS does not allow omitting #{@param}", "choose a keyword declared as ?#{@param}: in RBS")
      end
      true
    end

    # @rbs found: Rename::Edit
    # @rbs default: Prism::Node
    def omit(found, default) #: void
      path = found.path
      line = line_of(found)
      call = call_at(found)
      args = Array(call&.arguments&.arguments)
      if !call || call.block.is_a?(Prism::BlockArgumentNode) || args.any? { _1.is_a?(Prism::SplatNode) || _1.is_a?(Prism::ForwardingArgumentsNode) }
        return refuse(path, line, "the call forwards arguments or a block", "pass the arguments explicitly")
      end
      hash = args.last
      return unless hash.is_a?(Prism::KeywordHashNode)
      names = [] #: Array[String]
      match = nil #: Prism::AssocNode?
      hash.elements.each do |element|
        unless element.is_a?(Prism::AssocNode) && (key = element.key).is_a?(Prism::SymbolNode)
          return refuse(path, line, "** or a dynamic key may supply #{@param}", "spell out the keywords")
        end
        name = key.unescaped
        return refuse(path, line, "the call repeats the keyword #{name}", "pass each keyword once") if names.include?(name)
        names << name
        match = element if name == @param.to_s
      end
      return unless match
      value = match.value
      same = if default.is_a?(Prism::IntegerNode) && value.is_a?(Prism::IntegerNode)
        default.value == value.value
      else
        literal(default) == literal(value)
      end
      return unless same
      remove_argument(path, call, args.take(args.size - 1) + hash.elements, match)
    end

    # Delete one adjacent separator so nested calls keep their own edits.
    # Keep empty parentheses even on a bare call to avoid reading a local.
    # @rbs path: String
    # @rbs call: Prism::CallNode
    # @rbs args: Array[Prism::Node]
    # @rbs match: Prism::AssocNode
    def remove_argument(path, call, args, match) #: void
      index = args.index(match) or return
      from = match.location.start_offset
      to = match.location.end_offset
      text = ""
      if (following = args.fetch(index + 1, nil))
        to = following.location.start_offset
      elsif index.positive?
        from = args.fetch(index - 1).location.end_offset
      elsif (close = call.closing_loc)
        to = close.start_offset
      elsif (message = call.message_loc)
        from = message.end_offset
        text = "()"
      end
      removed = @source.text(path).byteslice(from, to - from).to_s
      if removed.match?(/[\n#]/)
        return refuse(path, match.location.start_line, "a comment or newline separates the arguments", "put the arguments together on one line")
      end
      edit(path, from, to, text, "call")
    end
  end
end
