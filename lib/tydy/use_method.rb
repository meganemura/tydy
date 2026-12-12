# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # Replace a statement by a call of a private method. Only reads of
  # one local may stand for the parameter: moving an arbitrary expression
  # to the call could evaluate it earlier or fewer times.
  class UseMethod < Plan
    # @rbs @checked: Calls
    # @rbs @path: String
    # @rbs @line: Integer
    # @rbs @result: String

    # @rbs rename: Rename
    # @rbs source: Source
    # @rbs hierarchy: Hierarchy
    # @rbs at: String
    def initialize(rename, source, hierarchy, at:) #: void
      super(rename, source, hierarchy)
      match = at.match(/\A(.+):(\d+)\z/) or raise ArgumentError, "the place is FILE:LINE"
      @path = match[1].to_s
      @line = match[2].to_i
      @checked = rename.calls
      @result = ""
      plan
    end

    # The selected line held exactly the matched calls. Everywhere else,
    # including the body of the helper, calls must stay put.
    # @rbs after: Calls
    def differences(after) #: Array[[String, Integer, Integer]]
      a = keys(@checked)
      b = keys(after)
      diff = (a.keys | b.keys).filter_map { |k| [k, a[k].to_i, b[k].to_i] unless a[k] == b[k] } #: Array[[String, Integer, Integer]]
      added = on_line(after, @line)
      call = added.first
      unless added.size == 1 && call && call.kind == "typed" && call.decls == [target.to_s] && call.data["return_type"] == @result
        diff << ["expected one call to #{target} returning #{@result}", 1, 0]
      end
      diff
    end

    private

    # @rbs reason: String
    # @rbs fix: String
    def stop(reason, fix) #: nil
      refuse(@path, @line, reason, fix)
    end

    def plan #: void
      return unless alone? && find_def && blockers.empty?
      definition = @def or return
      unless target.kind == :instance && @hierarchy.private?(target, [target.owner]) && @def_path == @path &&
          target.name.match?(/\A[a-z_]\w*[!?]?\z/) && !Move::KEYWORDS.include?(target.name)
        return stop("#{target} is not a private instance helper in this file", "choose a private helper in the same class and file")
      end
      params = definition.parameters
      arg = params&.requireds&.first
      body = definition.body
      unless params && params.compact_child_nodes.size == 1 && arg.is_a?(Prism::RequiredParameterNode) &&
          body.is_a?(Prism::StatementsNode) && body.body.size == 1 && (expr = body.body.first).is_a?(Prism::CallNode)
        return stop("#{target} needs one required parameter and one expression", "extract a single expression first")
      end
      reads = [] #: Array[Symbol]
      pattern = shape(expr, reads)
      unless pattern && reads.uniq == [arg.name] && expr.location.start_line == expr.location.end_line
        return stop("#{target} does more than call methods on its argument", "choose a one-line expression of just the parameter")
      end
      site = statement or return
      locals = [] #: Array[Symbol]
      unless shape(site, locals) == pattern && locals.uniq.size == 1
        return stop("the expression does not match #{target} with one local", "use the same local at each occurrence of the parameter")
      end
      return unless same_calls?(expr, site)
      edit(@path, site.location.start_offset, site.location.end_offset, "#{target.name}(#{locals.fetch(0)})", "call")
    end

    # The receiver and arguments stay in order. Each leaf must be a
    # variable. Writes, blocks and conditional calls are not ordinary sends.
    # @rbs node: Prism::Node
    # @rbs reads: Array[Symbol]
    def shape(node, reads) #: String?
      if node.is_a?(Prism::LocalVariableReadNode)
        reads << node.name
        return "_"
      end
      return unless node.is_a?(Prism::CallNode) && (receiver = node.receiver) && !node.block && !node.attribute_write? && !node.safe_navigation?
      parts = [receiver, *Array(node.arguments&.arguments)].map { shape(_1, reads) }
      return if parts.include?(nil)
      "#{node.name}(#{parts.join(",")})"
    end

    # A whole statement in a def avoids rewriting an assignment target,
    # a pattern, or just the receiver of a longer call.
    def statement #: Prism::CallNode?
      found = nil #: Prism::CallNode?
      @source.each_visit(@path) do |visit|
        node = visit.node
        if node.is_a?(Prism::CallNode) && %i[using refine].include?(node.name)
          return stop("the file may activate refinements", "choose a file without refinements")
        end
        next unless visit.owner == target.owner && !visit.singleton && node.is_a?(Prism::DefNode) && !node.receiver
        next if node.name.to_s == target.name || node.locals.include?(target.name.to_sym)
        body = node.body
        next unless body.is_a?(Prism::StatementsNode)
        body.body.each do |expr|
          next unless expr.is_a?(Prism::CallNode) && expr.location.start_line == @line && expr.location.end_line == @line
          found = expr if @source.text(@path).lines[@line - 1].to_s.strip.b == expr.slice.b
        end
      end
      found || stop("no separate statement in another instance method of #{target.owner}", "choose a whole line outside blocks, with no local named #{target.name}")
    end

    # One checker location can name both the left operand and the outer
    # operator. Match by name as well, refusing ambiguous positions.
    # @rbs expr: Prism::CallNode
    def trace(expr) #: Array[Calls::Call]?
      remaining = on_line(@checked, expr.location.start_line)
      trace = [] #: Array[Calls::Call]
      stack = [expr] #: Array[Prism::Node]
      while (node = stack.pop)
        next unless node.is_a?(Prism::CallNode)
        hits = remaining.select { _1.name == node.name.to_s && @source.offset(@path, _1.line, _1.column) == node.location.start_offset }
        call = hits.first
        return unless hits.size == 1 && call && call.kind == "typed" && call.decls.size == 1
        return if call.decls.include?(target.to_s)
        return if [call.receiver_type, call.data["return_type"]].any? { _1.to_s.empty? || _1.to_s.include?("untyped") }
        remaining.delete(call)
        trace << call
        stack.concat(Array(node.arguments&.arguments).reverse)
        stack << node.receiver if node.receiver
      end
      remaining.empty? ? trace : nil
    end

    # @rbs expr: Prism::CallNode
    # @rbs site: Prism::CallNode
    def same_calls?(expr, site) #: bool?
      a = trace(expr)
      b = trace(site)
      unless a && b
        return stop("the checker did not identify every call uniquely", "type the receivers and put the expression on its own line")
      end
      a.each_with_index do |call, i|
        other = b.fetch(i)
        unless key(call) == key(other)
          return stop("#{target} uses #{key(call)} but the statement uses #{key(other)}", "extract a separate helper for this receiver type")
        end
      end
      @result = a.fetch(0).data["return_type"].to_s
      true
    end

    # @rbs checked: Calls
    # @rbs line: Integer
    def on_line(checked, line) #: Array[Calls::Call]
      checked.each_call.select { _1.path == @path && _1.line == line }
    end

    # @rbs call: Calls::Call
    def key(call) #: String
      [call.name, call.kind, call.receiver_type, call.data["return_type"], call.decls.sort].to_s
    end

    # @rbs checked: Calls
    def keys(checked) #: Hash[String, Integer]
      list = checked.each_call.filter_map do |c|
        [c.path, c.line, c.column, key(c)].to_s unless c.path == @path && c.line == @line
      end
      list += checked.diagnostics.map { |path, d| [path, d].to_s }
      list.tally
    end
  end
end
