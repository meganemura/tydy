# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # A parameter renamed in the def, its body, its rbs-inline comments, and
  # the signature. A keyword parameter is renamed at every call too, so a
  # call that passes keywords through a double splat refuses it.
  class Param < Plan
    # @rbs @from: String
    # @rbs @to: String
    # @rbs @keyword: bool

    # @rbs rename: Rename
    # @rbs source: Source
    # @rbs hierarchy: Hierarchy
    # @rbs from: String
    # @rbs to: String
    def initialize(rename, source, hierarchy, from:, to:) #: void
      super(rename, source, hierarchy)
      @from = from
      @to = to
      @keyword = false
      plan
      @blockers = @blockers.uniq
    end

    private

    def plan #: void
      return refuse("", 0, "#{@to} is not a local variable name") unless @to.match?(/\A[a-z_][A-Za-z0-9_]*\z/) && !Move::KEYWORDS.include?(@to)
      return unless find_def
      definition = @def or return
      line = definition.location.start_line
      param = parameter or return refuse(@def_path, line, "#{target} has no parameter #{@from}")
      @keyword = param.is_a?(Prism::RequiredKeywordParameterNode) || param.is_a?(Prism::OptionalKeywordParameterNode)
      return unless !@keyword || (alone? && plain_places?)
      return unless free?
      start = name_offset(param) or return refuse(@def_path, line, "#{@from} has no name to change")
      edit(@def_path, start, start + @from.bytesize, @to, "def")
      body_reads
      comments
      calls.each { relabel(_1) } if @keyword
      change_signatures { |fn| renamed(fn) }
    end

    # @rbs return: Prism::Node?
    def parameter
      definition = @def or return
      params = definition.parameters or return
      params.compact_child_nodes.find { param_name(_1).to_s == @from }
    end

    # Each kind of parameter by name, so the type checker sees every class.
    # @rbs node: Prism::Node
    # @rbs return: Symbol?
    def param_name(node)
      case node
      when Prism::RequiredParameterNode, Prism::OptionalParameterNode, Prism::RequiredKeywordParameterNode, Prism::OptionalKeywordParameterNode
        node.name
      when Prism::RestParameterNode, Prism::KeywordRestParameterNode, Prism::BlockParameterNode, Prism::BlockLocalVariableNode
        node.name
      end
    end

    # A splat, a double splat, and a block parameter start with their sigil.
    # @rbs node: Prism::Node
    # @rbs return: Integer?
    def name_offset(node)
      case node
      when Prism::RestParameterNode, Prism::KeywordRestParameterNode, Prism::BlockParameterNode
        node.name_loc&.start_offset
      else
        node.location.start_offset
      end
    end

    # @rbs node: Prism::Node
    # @rbs return: [Symbol, Integer]?
    def local(node)
      case node
      when Prism::LocalVariableReadNode, Prism::LocalVariableWriteNode, Prism::LocalVariableTargetNode
        [node.name, node.depth]
      when Prism::LocalVariableOperatorWriteNode, Prism::LocalVariableAndWriteNode, Prism::LocalVariableOrWriteNode
        [node.name, node.depth]
      end
    end

    # The new name must not be a local or a parameter already, nor a method
    # the body calls without a receiver, which the local would hide.
    def free? #: bool
      definition = @def or return false
      line = definition.location.start_line
      clash = false
      stack = [definition] #: Array[Prism::Node]
      while (node = stack.pop)
        case node
        when Prism::CallNode
          clash = true if node.receiver.nil? && node.name.to_s == @to
          return !refuse(@def_path, line, "the body calls #{node.name}, which reads the locals") if node.receiver.nil? && %i[binding local_variables].include?(node.name)
        when Prism::ForwardingSuperNode
          return !refuse(@def_path, line, "a bare super passes #{@from} on by position and keyword") if @keyword
        else
          clash = true if local(node)&.first.to_s == @to || param_name(node).to_s == @to
        end
        node.compact_child_nodes.each { stack << _1 }
      end
      clash ? !refuse(@def_path, line, "#{@to} is already a local, a parameter, or a call in #{target}", "choose another name") : true
    end

    def body_reads #: void
      definition = @def or return
      stack = [[definition.body, 0]] #: Array[[Prism::Node?, Integer]]
      while (item = stack.pop)
        node, depth = item
        next unless node
        if local(node) == [@from.to_sym, depth]
          start = node.location.start_offset
          edit(@def_path, start, start + @from.bytesize, @to, "local")
        end
        inner = depth + (node.is_a?(Prism::BlockNode) || node.is_a?(Prism::LambdaNode) ? 1 : 0)
        node.compact_child_nodes.each { stack << [_1, inner] }
      end
    end

    # `# @rbs from:` above the def, and the keyword in an rbs-inline type.
    def comments #: void
      definition = @def or return
      text = @source.text(@def_path)
      stop = line_start(text, definition.location.start_offset)
      from = stop
      from = line_start(text, from - 1) while from.positive? && comment_line?(text, line_start(text, from - 1), from)
      while from < stop
        to = line_end(text, from)
        line = text.byteslice(from, to - from).to_s
        if (m = line.match(/\A(\s*# @rbs )#{Regexp.escape(@from)}(:.*)\z/m))
          edit(@def_path, from, to, "#{m[1]}#{@to}#{m[2]}", "signature")
        end
        from = to
      end
      change_inline_types { |fn| renamed(fn) }
    end

    # @rbs fn: RBS::Types::Function
    def renamed(fn) #: RBS::Types::Function
      name = ->(p) { p.name.to_s == @from ? RBS::Types::Function::Param.new(type: p.type, name: @to.to_sym, location: nil) : p }
      keys = ->(h) { h.to_h { |k, v| [k.to_s == @from ? @to.to_sym : k, v] } }
      fn.update(required_positionals: fn.required_positionals.map(&name), optional_positionals: fn.optional_positionals.map(&name),
                required_keywords: keys.call(fn.required_keywords), optional_keywords: keys.call(fn.optional_keywords))
    end

    # @rbs found: Rename::Edit
    def relabel(found) #: void
      call = call_at(found) or return refuse(found.path, line_of(found), "the call is not a plain call")
      args = call.arguments&.arguments || []
      hash = args.last
      return unless hash.is_a?(Prism::KeywordHashNode)
      hash.elements.each do |e|
        if e.is_a?(Prism::AssocSplatNode)
          return refuse(found.path, call.location.start_line, "**#{e.value&.slice} may hold #{@from}", "pass the keyword by name")
        end
        next unless e.is_a?(Prism::AssocNode) && e.key.is_a?(Prism::SymbolNode) && e.key.unescaped == @from
        if e.value.is_a?(Prism::ImplicitNode)
          edit(found.path, e.location.start_offset, e.location.end_offset, "#{@to}: #{@from}", "call")
        else
          loc = e.key.value_loc or next
          edit(found.path, loc.start_offset, loc.end_offset, @to, "call")
        end
      end
    end
  end
end
