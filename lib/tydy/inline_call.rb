# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # Bypass one forwarding call. Only the message changes, so even arguments
  # that raise or have side effects stay in their original evaluation order.
  class InlineCall < Plan
    # @rbs @path: String
    # @rbs @line: Integer
    # @rbs @column: Integer
    # @rbs @to: Target

    # @rbs rename: Rename
    # @rbs source: Source
    # @rbs hierarchy: Hierarchy
    # @rbs at: String
    def initialize(rename, source, hierarchy, at:) #: void
      super(rename, source, hierarchy)
      match = at.match(/\A(.+):(\d+)\z/) or raise ArgumentError, "the place is FILE:LINE"
      @path = match[1].to_s
      @line = match[2].to_i
      @column = 0
      @to = target
      plan
    end

    # @rbs after: Calls
    def differences(after) #: Array[[String, Integer, Integer]]
      a = keys(@rename.calls, true)
      b = keys(after, false)
      (a.keys | b.keys).filter_map { |k| [k, a[k].to_i, b[k].to_i] unless a[k] == b[k] }
    end

    private

    # @rbs reason: String
    # @rbs fix: String
    def stop(reason, fix) #: nil
      refuse(@path, @line, reason, fix)
    end

    def plan #: void
      return unless ok? && alone? && find_def
      definition = @def or return
      params = required(definition)
      body = Inline.expression(definition)
      unless target.kind == :instance && params && body.is_a?(Prism::CallNode) && !body.receiver && !body.block &&
          params.uniq == params && Array(body.arguments&.arguments).map { _1.name if _1.is_a?(Prism::LocalVariableReadNode) } == params
        return stop("#{target} does more than forward its arguments", "forward each required positional parameter once in order to one implicit self call")
      end
      @to = Target.new(target.owner, body.name.to_s, :instance)
      unless @to.name != target.name && [target, @to].all? { _1.name.match?(/\A[a-z_]\w*[!?]?\z/) && !Move::KEYWORDS.include?(_1.name) }
        return stop("#{target} calls #{@to}", "forward to a different ordinary method")
      end
      hits = calls.select { _1.path == @path && line_of(_1) == @line }
      found = hits.first
      site = found && call_at(found)
      unless hits.size == 1 && found && site && !site.receiver && !site.block && site.name.to_s == target.name
        return stop("expected one call to #{target} on implicit self without a block", "select a single direct call on its own line")
      end
      args = Array(site.arguments&.arguments)
      if args.size != params.size || args.any? { _1.is_a?(Prism::SplatNode) || _1.is_a?(Prism::ForwardingArgumentsNode) || _1.is_a?(Prism::KeywordHashNode) }
        return stop("the arguments do not match the wrapper", "pass one positional argument per parameter")
      end
      original = checked(@path, site, target)
      forwarded = checked(@def_path, body, @to)
      unless original && forwarded && original.data["return_type"] == forwarded.data["return_type"]
        return stop("the checker cannot confirm #{target} and #{@to} with the same result", "give both calls unique declarations and the same concrete return type")
      end
      @column = original.column
      return unless stable?(site, params.size)
      edit(@path, found.from, found.to, @to.name, "call")
    end

    # @rbs definition: Prism::DefNode
    def required(definition) #: Array[Symbol]?
      nodes = Array(definition.parameters&.compact_child_nodes)
      names = nodes.filter_map { _1.name if _1.is_a?(Prism::RequiredParameterNode) }
      names if names.size == nodes.size
    end

    # @rbs path: String
    # @rbs node: Prism::CallNode
    # @rbs method: Target
    def checked(path, node, method) #: Calls::Call?
      hits = @rename.calls.named(method.name).select do |c|
        c.path == path && c.line == node.location.start_line && @source.offset(path, c.line, c.column) == node.location.start_offset
      end
      call = hits.first
      return unless hits.size == 1 && call && call.kind == "typed" && call.decls == [method.to_s] && !call.built?
      return unless ["self", method.owner].include?(call.receiver_type.to_s)
      result = call.data["return_type"].to_s
      call unless result.empty? || result.include?("untyped")
    end

    # A resolved call can still be one branch of an overloaded signature
    # or a declaration supplied by a mixin.
    # @rbs arity: Integer
    def public_methods?(arity) #: bool
      owner = RBS::TypeName.parse(target.owner)
      entry = @hierarchy.env.class_entry(owner, normalized: true) or return false
      entry.each_decl do |decl|
        return false if decl.members.any? { _1.is_a?(RBS::AST::Members::Prepend) }
      end
      definition = RBS::DefinitionBuilder.new(env: @hierarchy.env).build_instance(owner)
      [target, @to].all? do |method|
        member = definition.methods[method.name.to_sym]
        next false unless member && member.defined_in == owner && member.accessibility == :public && !member.super_method && !member.alias_of
        type = member.method_types.first
        next false unless member.method_types.size == 1 && type && !type.block
        fn = type.type
        fn.is_a?(RBS::Types::Function) && fn.required_positionals.size == arity && fn.optional_positionals.empty? &&
          fn.rest_positionals.nil? && fn.trailing_positionals.empty? && fn.required_keywords.empty? && fn.optional_keywords.empty? && fn.rest_keywords.nil?
      end
    rescue RBS::BaseError
      false
    end

    # RBS cannot see a second Ruby definition, a singleton override, or a
    # change of self inside an instance_eval block. Check the source too.
    # @rbs site: Prism::CallNode
    # @rbs arity: Integer
    def stable?(site, arity) #: bool?
      unless @hierarchy.family(@to) == [@to.to_s] && @hierarchy.below(target.owner).empty? &&
          public_methods?(arity)
        return stop("dispatch or visibility may differ for #{target} and #{@to}", "choose two public methods in one class without overrides or subclasses")
      end
      visit = @source.visits_at(@path, site.location.start_offset).find { _1.node.equal?(site) }
      scope = visit&.scopes&.first
      unless visit && visit.owner == target.owner && !visit.singleton && visit.scopes.size == 1 && scope.is_a?(Prism::DefNode) &&
          !scope.locals.include?(@to.name.to_sym)
        return stop("the call may see another self or a local named #{@to.name}", "select an instance method of #{target.owner} outside blocks and avoid shadowing")
      end
      defs = [] #: Array[Prism::DefNode]
      edges = {} #: Hash[Symbol, Array[Symbol]]
      @source.ruby_paths.each do |path|
        return refuse(path, 1, "cannot inspect method lookup in this file", "fix the syntax first") unless @source.tree(path).success?
        @source.each_visit(path) do |v|
          node = v.node
          if node.is_a?(Prism::DefNode) && [target.name, @to.name].include?(node.name.to_s)
            if v.singleton || node.receiver || v.scopes.any?
              return refuse(path, node.location.start_line, "a singleton or nested def may override #{node.name}", "use plain class definitions")
            end
            defs << node if v.owner == target.owner
          end
          method = v.scopes.first
          if node.is_a?(Prism::CallNode) && v.owner == target.owner && method.is_a?(Prism::DefNode)
            (edges[method.name] ||= []) << node.name
          end
          if (reason = hazard(path, v))
            return refuse(path, node.location.start_line, reason, "keep the forwarding call until dispatch and the call stack are independent of it")
          end
        end
      end
      dest = defs.find { _1.name.to_s == @to.name }
      unless defs.size == 2 && dest && required(dest)&.size == arity
        return stop("expected one definition each of #{target} and #{@to} with matching parameters", "use a single public def with required positional parameters for each method")
      end
      reached = [@to.name.to_sym]
      reached.each do |name|
        Array(edges[name]).each do |callee|
          if callee == @to.name.to_sym || callee == target.name.to_sym
            return stop("#{@to} can recurse through #{callee}", "choose a nonrecursive implementation")
          end
          reached << callee unless reached.include?(callee)
        end
      end
      true
    end

    STACK = %i[caller caller_locations backtrace backtrace_locations set_trace_func].freeze #: Array[Symbol]
    LOOKUP = %i[prepend refine using define_method define_singleton_method alias_method remove_method undef_method
      class_eval module_eval instance_eval class_exec module_exec instance_exec eval].freeze #: Array[Symbol]

    REFLECTION = %i[send __send__ public_send method public_method instance_method public_instance_method].freeze #: Array[Symbol]
    MUTATORS = %i[private protected public attr attr_reader attr_writer attr_accessor].freeze #: Array[Symbol]

    # @rbs path: String
    # @rbs visit: Source::Visit
    def hazard(path, visit) #: String?
      node = visit.node
      case node
      when Prism::ClassNode
        if node.superclass
          owner = target.owner.split("::").last
          if node.constant_path.slice.split("::").last == owner || node.superclass.slice.split("::").last == owner
            return "a Ruby superclass or subclass can change dispatch for #{target} or #{@to}"
          end
        end
      when Prism::CallNode
        return "#{node.name} can observe the missing stack frame" if STACK.include?(node.name)
        return "#{node.name} can change method lookup" if LOOKUP.include?(node.name)
        if REFLECTION.include?(node.name)
          key = node.arguments&.arguments&.first
          sensitive = STACK + LOOKUP + REFLECTION + MUTATORS + [:extend, target.name.to_sym, @to.name.to_sym]
          unless key.is_a?(Prism::SymbolNode) && !sensitive.include?(key.unescaped.to_sym)
            return "#{node.name} may inspect the stack or change dispatch"
          end
        end
        if MUTATORS.include?(node.name) && (visit.singleton || node.receiver)
          return "#{node.name} can install or hide a method on another object"
        end
        if node.name == :extend && (node.receiver || visit.scopes.any?)
          call = @rename.calls.named("extend").find { _1.path == path && @source.offset(path, _1.line, _1.column) == node.location.start_offset }
          return "extend can install a singleton override" unless call && call.kind == "typed" && %w[::Module ::Class].include?(call.receiver_type.to_s)
        end
        if node.name == :new && node.receiver&.slice == "Class" && node.arguments
          return "Class.new can create a subclass outside the RBS"
        end
        if visit.owner == target.owner && visit.scopes.empty?
          return "#{node.name} can change dispatch or visibility"
        end
      when Prism::UndefNode, Prism::AliasMethodNode
        return "the class changes a method by name" if visit.owner == target.owner || visit.singleton
      when Prism::ConstantReadNode, Prism::ConstantPathNode
        return "TracePoint can observe the missing stack frame" if node.name == :TracePoint
      end
      nil
    end

    # Only one message and declaration change. Calls in its arguments
    # shift by the difference in the lengths of the two names.
    # @rbs checked: Calls
    # @rbs before: bool
    def keys(checked, before) #: Hash[String, Integer]
      list = checked.each_call.map do |c|
        same_line = before && c.path == @path && c.line == @line
        selected = same_line && c.column == @column && c.name == target.name
        column = c.column + (same_line && c.column > @column ? @to.name.size - target.name.size : 0)
        [c.path, c.line, column, c.node, c.kind, c.built?, selected ? @to.name : c.name, c.receiver_type,
          c.data["return_type"], selected ? [@to.to_s] : c.decls.sort].to_s
      end
      list += checked.diagnostics.map { |path, d| [path, d].to_s }
      list += checked.files.map { [_1["path"], _1["kind"], _1["status"]].to_s }
      list.tally
    end
  end
end
