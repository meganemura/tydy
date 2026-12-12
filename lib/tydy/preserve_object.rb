# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # A reader can raise or mutate its receiver. Move reads to the very
  # start of a private method in memory, and only suggest the change.
  class PreserveObject < Plan
    # @rbs @removed: Array[Calls::Call]
    # @rbs @builder: RBS::DefinitionBuilder

    attr_reader :candidate #: Hash[Symbol, untyped]?
    attr_reader :sites #: Array[Hash[Symbol, untyped]]

    # @rbs rename: Rename
    # @rbs source: Source
    # @rbs hierarchy: Hierarchy
    def initialize(rename, source, hierarchy) #: void
      super
      @builder = RBS::DefinitionBuilder.new(env: hierarchy.env)
      @removed = []
      @sites = []
      plan
    rescue RBS::BaseError
      refuse(@def_path, 0, "cannot resolve the reader signatures", "check the project RBS with Steep")
    ensure
      @edits.clear
    end

    private

    def plan #: void
      # Report mismatched callers even when the project also has
      # unresolved references that prevent a complete migration.
      groups = calls.filter_map do |found|
        call = call_at(found)
        args = Array(call&.arguments&.arguments)
        if !call || call.block || call.safe_navigation? || args.any? { _1.is_a?(Prism::SplatNode) || _1.is_a?(Prism::ForwardingArgumentsNode) || _1.is_a?(Prism::KeywordHashNode) }
          refuse(found.path, line_of(found), "the call has a block, forwarding, safe navigation or non-positional arguments", "use explicit positional calls without a block")
          next
        end
        group = readers(found, args) or next
        [found, args, group]
      end #: Array[[Rename::Edit, Array[Prism::Node], Array[Integer]]]
      return unless parameter_change?
      definition = @def or return
      line = definition.location.start_line
      unless target.kind == :instance && target.name != "initialize" && @hierarchy.private?(target, [target.owner]) && private_in_ruby?(definition)
        return refuse(@def_path, line, "#{target} is not a private instance method in both Ruby and RBS", "choose a private helper")
      end
      params = definition.parameters
      body = definition.body
      unless params && params.compact_child_nodes == params.requireds && params.requireds.all? { _1.is_a?(Prism::RequiredParameterNode) } &&
          body.is_a?(Prism::StatementsNode) && !definition.equal_loc
        return refuse(@def_path, line, "the method has no plain entry point", "use a regular def with required positional parameters and no rescue or ensure")
      end
      positions = groups.fetch(0).last
      groups.each do |found, args, indexes|
        unless args.size == params.requireds.size && indexes == positions
          return refuse(found.path, line_of(found), "the reader positions differ between calls", "keep the original parameters")
        end
        positions.each do |i|
          node = args.fetch(i)
          return unless node.is_a?(Prism::CallNode) && reader(found.path, node)
        end
        first = args.fetch(positions.first.to_i)
        last = args.fetch(positions.last.to_i)
        unless first.is_a?(Prism::CallNode) && first.receiver && first.location.start_line == last.location.end_line
          return refuse(found.path, line_of(found), "the readers span lines", "put the reads together on one line")
        end
        object = first.receiver.slice
        edit(found.path, first.location.start_offset, last.location.end_offset, object, "call")
        sites << { path: found.path, line: line_of(found), object: object }
      end
      names = positions.map { params.requireds.fetch(_1).slice }
      original = @removed.first(positions.size)
      type = original.first&.receiver_type.to_s
      unless @removed.each_slice(positions.size).all? { |list| list.map { key(_1) } == original.map { key(_1) } }
        return refuse(@def_path, line, "the calls read different methods or types", "use the same readers in the same order on one object type")
      end
      local = sites.fetch(0).fetch(:object).to_s
      local = "whole" unless local.match?(/\A[a-z]\w*\z/)
      local = "whole_#{local}" while definition.slice.match?(/\b#{Regexp.escape(local)}\b/)
      reads = original.each_with_index.map { |call, i| "#{names.fetch(i)} = #{local}.#{call.name}" }
      from = params.requireds.fetch(positions.first.to_i).location
      to = params.requireds.fetch(positions.last.to_i).location
      return refuse(@def_path, line, "the parameters span lines", "put the parameters together on one line") unless from.start_line == to.end_line
      edit(@def_path, from.start_offset, to.end_offset, local, "def")
      at = body.location.start_offset
      edit(@def_path, at, at, reads.join("; ") + "; ", "reads")
      sig = @rename.edits.find { _1.why == "signature" }
      method = sig && member_at(sig.path, sig.from)&.overloads&.first&.method_type
      unless method && !method.block && method.type_params.empty?
        return refuse(@def_path, line, "the signature is generic or accepts a block", "choose a plain method signature without a block")
      end
      return unless change_signatures { |fn| signature(fn, type, local, positions, params.requireds.size, original) }
      return unless check(body.location.start_line, original)
      @candidate = { parameters: names, object: local, type: type, readers: original.flat_map(&:decls), entry: reads,
                     rbs: edits.fetch(-1).text.strip }
    end

    # @rbs definition: Prism::DefNode
    def private_in_ruby?(definition) #: bool
      @source.each_visit(@def_path) do |visit|
        body = visit.node
        next unless visit.owner == target.owner && body.is_a?(Prism::StatementsNode) && visit.scopes.empty?
        hidden = false
        body.body.each do |statement|
          return hidden if statement == definition
          next unless statement.is_a?(Prism::CallNode) && !statement.receiver && %i[public protected private].include?(statement.name)
          return statement.name == :private if statement.arguments&.arguments&.include?(definition)
          hidden = statement.name == :private unless statement.arguments
        end
      end
      false
    end

    # @rbs found: Rename::Edit
    # @rbs args: Array[Prism::Node]
    def readers(found, args) #: Array[Integer]?
      by_local = {} #: Hash[Symbol, Array[Integer]]
      args.each_with_index do |arg, i|
        next unless arg.is_a?(Prism::CallNode) && arg.call_operator == "." && !arg.arguments && !arg.block
        receiver = arg.receiver
        (by_local[receiver.name] ||= []) << i if receiver.is_a?(Prism::LocalVariableReadNode)
      end
      multiple = by_local.values.select { _1.size >= 2 }
      group = multiple.first
      names = Array(group).filter_map do |i|
        arg = args.fetch(i)
        arg.name if arg.is_a?(Prism::CallNode)
      end
      unless multiple.one? && group && names.uniq.size == group.size
        return refuse(found.path, line_of(found), "expected distinct readers on one local", "pass adjacent reads of one object at every call")
      end
      if group.last.to_i - group.first.to_i + 1 != group.size
        return refuse(found.path, line_of(found), "another argument separates the readers", "keep the evaluation order intact")
      end
      unless args.drop(group.last.to_i + 1).all? { _1.is_a?(Prism::LocalVariableReadNode) || literal(_1) }
        return refuse(found.path, line_of(found), "a later argument could run before the readers", "keep the reads at the call site")
      end
      group
    end

    # @rbs path: String
    # @rbs node: Prism::CallNode
    def reader(path, node) #: bool
      loc = node.location
      hits = @rename.calls.named(node.name.to_s).select do |call|
        call.path == path && call.line == loc.start_line && call.column == loc.start_character_column &&
          call.data.dig("end", "line") == loc.end_line && call.data.dig("end", "column") == loc.end_character_column
      end
      call = hits.first
      owner = call&.receiver_type.to_s
      if hits.one? && call && call.kind == "typed" && owner.match?(/\A(?:::[A-Z]\w*)+\z/) &&
          call.decls == ["#{owner}##{node.name}"] && node.name.to_s.match?(/\A[a-z_]\w*[!?]?\z/)
        name = RBS::TypeName.parse(owner)
        method = @builder.build_instance(name).methods[node.name]
        signature = method&.method_types&.first
        fn = signature&.type
        if method && method.accessibility == :public && method.method_types.one? && signature && signature.type_params.empty? &&
            !signature.block && fn.is_a?(RBS::Types::Function) && fn.empty? && !fn.return_type.to_s.include?("untyped") &&
            fn.return_type.to_s == call.data["return_type"] && @hierarchy.family(Target.parse(call.decls.fetch(0))).one?
          @removed << call
          return true
        end
      end
      refuse(path, loc.start_line, "#{node.slice} has no unique public reader with a concrete result", "use a direct reader without arguments, overrides or overloads")
      false
    end

    # @rbs fn: RBS::Types::Function
    # @rbs type: String
    # @rbs local: String
    # @rbs positions: Array[Integer]
    # @rbs count: Integer
    # @rbs original: Array[Calls::Call]
    def signature(fn, type, local, positions, count, original) #: RBS::Types::Function?
      args = fn.required_positionals
      return unless args.size == count && !fn.has_keyword? && !fn.forwarding? && !fn.rest_positionals &&
        fn.optional_positionals.empty? && fn.trailing_positionals.empty?
      return unless positions.map { args.fetch(_1).type.to_s } == original.map { _1.data["return_type"] }
      instance = RBS::Types::ClassInstance.new(name: RBS::TypeName.parse(type), args: [], location: nil)
      arg = RBS::Types::Function::Param.new(type: instance, name: local.to_sym, location: nil)
      fn.update(required_positionals: args.first(positions.first.to_i) + [arg] + args.drop(positions.last.to_i + 1))
    end

    # @rbs call: Calls::Call
    def key(call) #: Array[untyped]
      [call.kind, call.name, call.receiver_type, call.data["return_type"], call.decls.sort]
    end

    # No line shifts. The only allowed differences are removing one
    # set of reads from each caller and adding one set to the helper.
    # @rbs line: Integer
    # @rbs original: Array[Calls::Call]
    def check(line, original) #: bool
      trial = {} #: Hash[String, String]
      edits.group_by(&:path).each do |path, list|
        text = @source.text(path).dup
        list.sort_by(&:from).reverse_each { |e| text[e.from...e.to] = e.text.b }
        trial[path] = text.force_encoding(Encoding::UTF_8)
      end
      after = SteepCalls.new(@source.root, overrides: trial).calls
      expected = @rename.calls.call_counts([])
      @removed.each do |call|
        id = [call.path, call.line, *key(call)].to_s
        expected[id] = expected.fetch(id, 0) - 1
      end
      original.each do |call|
        id = [@def_path, line, *key(call)].to_s
        expected[id] = expected.fetch(id, 0) + 1
      end
      return true if expected.reject { |_, n| n.zero? } == after.call_counts([])
      refuse(@def_path, line, "the in-memory trial changes other calls, diagnostics or file typing", "keep the existing arguments")
      false
    end
  end
end
