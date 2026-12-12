# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # The required positional parameters of a method put in a new order: the
  # def, every call's arguments, and the signature. Ruby fills the required
  # parameters first from the left, so the arguments after them stay where
  # they are, and a parameter after a splat is refused. Arguments run in the
  # order they are written, so a call whose arguments might see each other's
  # effects refuses it.
  class Reorder < Plan
    # @rbs @order: Array[String]
    # @rbs @permutation: Array[Integer]

    # @rbs rename: Rename
    # @rbs source: Source
    # @rbs hierarchy: Hierarchy
    # @rbs order: Array[String]
    def initialize(rename, source, hierarchy, order:) #: void
      super(rename, source, hierarchy)
      @order = order
      @permutation = []
      plan
      @blockers = @blockers.uniq
    end

    private

    def plan #: void
      return unless alone? && plain_places? && find_def
      definition = @def or return
      params = definition.parameters or return refuse(@def_path, definition.location.start_line, "#{target} takes no parameters")
      line = definition.location.start_line
      return refuse(@def_path, line, "a parameter after a splat takes the last arguments") unless params.posts.empty?
      names = params.requireds.map { _1.is_a?(Prism::RequiredParameterNode) ? _1.name.to_s : "" }
      unless @order.sort == names.sort && names.none?(&:empty?)
        return refuse(@def_path, line, "#{@order.join(',')} is not an order of #{names.join(',')}", "name every required positional parameter once")
      end
      @permutation = @order.map { names.index(_1).to_i }
      return refuse(@def_path, line, "the order is the same") if @permutation == (0...names.size).to_a
      return refuse(@def_path, line, "a bare super passes the arguments on in the old order") if bare_super?
      permute(@def_path, params.requireds)
      calls.each { reorder_call(_1) }
      change_inline_types { |fn| reordered(fn) }
      change_signatures { |fn| reordered(fn) }
    end

    # @rbs path: String
    # @rbs nodes: Array[Prism::Node]
    def permute(path, nodes) #: void
      texts = nodes.map { @source.text(path).byteslice(_1.location.start_offset, _1.location.length).to_s }
      @permutation.each_with_index do |from, to|
        next if from == to
        node = nodes.fetch(to)
        edit(path, node.location.start_offset, node.location.end_offset, texts.fetch(from), path == @def_path && node.is_a?(Prism::RequiredParameterNode) ? "def" : "call")
      end
    end

    # @rbs found: Rename::Edit
    def reorder_call(found) #: void
      call = call_at(found) or return refuse(found.path, line_of(found), "the call is not a plain call")
      line = call.location.start_line
      args = call.arguments&.arguments || []
      return refuse(found.path, line, "a splat may hold the arguments") if args.any? { _1.is_a?(Prism::SplatNode) || _1.is_a?(Prism::ForwardingArgumentsNode) }
      prefix = args.first(@permutation.size)
      return refuse(found.path, line, "the call passes #{args.size} arguments, fewer than the method requires") if prefix.size < @permutation.size || prefix.any? { _1.is_a?(Prism::KeywordHashNode) }
      return unless independent?(found.path, line, prefix)
      permute(found.path, prefix)
    end

    # One computation can move past reads only when they are stable.
    # Check only the reads whose order relative to it actually changes.
    # @rbs path: String
    # @rbs line: Integer
    # @rbs args: Array[Prism::Node]
    def independent?(path, line, args) #: bool
      busy = args.reject { |arg| Source.simple_node?(arg, PLAIN) }
      return true if busy.empty?
      if busy.size > 1
        return !!refuse(path, line, "#{busy.size} arguments run code, and their order may matter", "set them to local variables first")
      end
      computation = busy.fetch(0)
      from = args.index(computation).to_i
      to = @permutation.index(from).to_i
      unstable = @permutation.each_with_index.any? do |old, new_index|
        (old < from) != (new_index < to) && !@source.stable_read?(path, args.fetch(old), computation)
      end
      if unstable || sets_local?(computation)
        return !!refuse(path, line, "an argument runs code that may change what another argument reads", "set the arguments to fresh locals in their original order")
      end
      true
    end

    # @rbs node: Prism::Node
    def sets_local?(node) #: bool
      stack = [node] #: Array[Prism::Node]
      while (current = stack.pop)
        case current
        when Prism::LocalVariableWriteNode, Prism::LocalVariableOperatorWriteNode, Prism::LocalVariableOrWriteNode,
             Prism::LocalVariableAndWriteNode, Prism::LocalVariableTargetNode
          return true
        end
        current.compact_child_nodes.each { stack << _1 }
      end
      false
    end

    def bare_super? #: bool
      definition = @def or return false
      stack = [definition.body] #: Array[Prism::Node?]
      while (node = stack.pop)
        return true if node.is_a?(Prism::ForwardingSuperNode)
        node.compact_child_nodes.each { stack << _1 }
      end
      false
    end

    # @rbs fn: RBS::Types::Function
    def reordered(fn) #: RBS::Types::Function?
      return unless fn.required_positionals.size == @permutation.size && fn.trailing_positionals.empty?
      fn.update(required_positionals: @permutation.map { fn.required_positionals.fetch(_1) })
    end
  end
end
