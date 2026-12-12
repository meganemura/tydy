# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # Keep the boolean method for callers that decide at runtime. Check two
  # new public entry points and their proposed callers together in memory.
  class SplitFlag
    # @rbs @target: Target
    # @rbs @index: Integer
    # @rbs @names: Array[String]
    # @rbs @calls: Calls
    # @rbs @source: Source
    # @rbs @hierarchy: Hierarchy
    # @rbs @changes: Array[Rename::Edit]
    # @rbs @selected: Hash[Integer, String]
    # @rbs @shifts: Array[[String, Integer, Integer]]
    # @rbs @candidates: Array[Hash[Symbol, untyped]]

    attr_reader :records #: Array[Hash[Symbol, untyped]]
    attr_reader :result #: Hash[Symbol, untyped]

    # @rbs root: String
    # @rbs target: Target
    # @rbs position: String
    # @rbs names: Array[String]
    def initialize(root, target, position, names) #: void
      unless target.kind == :instance && target.owner.match?(/\A(?:::[A-Z]\w*)+\z/) && position.match?(/\A[1-9]\d*\z/) &&
          names.size == 2 && names.uniq.size == 2 && [target.name, *names].all? { _1.match?(/\A[a-z_]\w*[!?]?\z/) && !Move::KEYWORDS.include?(_1) }
        raise ArgumentError, "use an instance method, a position from 1 and two distinct method names"
      end
      @target = target
      @index = position.to_i - 1
      @names = names
      @calls = SteepCalls.check(root)
      @hierarchy = Hierarchy.load(@calls, root)
      @source = Source.new(root, @calls.ruby_paths)
      @records = []
      @result = { method: target.to_s, position: position.to_i }
      @changes = []
      @selected = {}
      @shifts = []
      @candidates = []
      plan
    end

    private

    # @rbs reason: String
    # @rbs fix: String
    def refuse(reason, fix) #: nil
      records << { blocker: { reason: reason, fix: fix } }
      result[:verdict] = "refused"
      nil
    end

    def plan #: void
      signature = declaration or return
      type = signature.overloads.fetch(0).method_type
      fn = type.type
      unless fn.is_a?(RBS::Types::Function) && @index < fn.required_positionals.size &&
          fn.required_positionals[@index]&.type.is_a?(RBS::Types::Bases::Bool) && fn.optional_positionals.empty? &&
          fn.trailing_positionals.empty? && !fn.rest_positionals && fn.required_keywords.empty? &&
          fn.optional_keywords.empty? && !fn.rest_keywords && !fn.return_type.to_s.match?(/\b(untyped|self|void|bot)\b/)
        return refuse("position #{@index + 1} must be a required bool in a plain signature", "choose required positional arguments and a concrete result")
      end
      pair = definition or return
      path, node = pair
      params = Array(node.parameters&.compact_child_nodes)
      unless params.size == fn.required_positionals.size && params.all? { _1.is_a?(Prism::RequiredParameterNode) }
        return refuse("Ruby parameters differ from the signature", "use the same required positional parameters in Ruby and RBS")
      end

      sites(params.size)
      unless @names.all? { @selected.value?(_1) }
        return refuse("expected typed calls passing both true and false", "check the arguments or use inline-param for a single shared value")
      end
      ruby = @names.each_with_index.map do |name, i|
        args = params.map(&:slice)
        rest = args.dup
        rest.delete_at(@index)
        args[@index] = i.zero? ? "true" : "false"
        "def #{name}(#{rest.join(', ')}) = self.#{@target.name}(#{args.join(', ')})"
      end
      remaining = fn.required_positionals.dup
      remaining.delete_at(@index)
      wrapper = type.update(type: fn.update(required_positionals: remaining))
      rbs = @names.map { "def #{_1}: #{wrapper}" }
      loc = signature.location or return refuse("no RBS source location", "choose a signature in a project file")
      return unless insert(path, node.location.end_line, node.location.start_column, ruby) &&
          insert(loc.buffer.name.to_s, loc.end_line, loc.start_column, rbs)
      unless verified?(path, node.location.end_line + 1, fn.return_type.to_s)
        return refuse("the trial changed dispatch, types or diagnostics", "review the method and callers before introducing public wrappers")
      end
      excluded = records.size
      records.concat(@candidates)
      result.merge!(candidates: @candidates.size, excluded: excluded, counts: @selected.values.tally, ruby: ruby, rbs: rbs,
                    impact: "Keep #{@target}. Review the new public methods, reflection and the extra stack frame.")
    rescue RBS::BaseError
      refuse("the class signatures could not be resolved", "check the RBS with Steep first")
    end

    def declaration #: RBS::AST::Members::MethodDefinition?
      owner = @target.owner
      type = RBS::TypeName.parse(owner)
      decls = @hierarchy.env.class_decls[type]&.each_decl&.to_a
      decl = decls&.first
      unless @calls.targets.one? && decls&.one? && decl.is_a?(RBS::AST::Declarations::Class) &&
          decl.type_params.empty? && !decl.super_class && @hierarchy.below(owner).empty? &&
          decl.members.none? { _1.is_a?(RBS::AST::Members::Include) || _1.is_a?(RBS::AST::Members::Prepend) }
        return refuse("#{owner} may share dispatch with subclasses, mixins or other declarations", "choose one class without inheritance in a single Steep target")
      end
      if (taken = @names.find { @hierarchy.answers?(owner, :instance, _1) })
        return refuse("#{owner} already answers #{taken}", "choose two unused method names")
      end
      resolved = RBS::DefinitionBuilder.new(env: @hierarchy.env).build_instance(type).methods[@target.name.to_sym]
      member = decl.members.find { _1.is_a?(RBS::AST::Members::MethodDefinition) && _1.kind == :instance && _1.name.to_s == @target.name }
      unless resolved && resolved.accessibility == :public && !resolved.super_method && !resolved.alias_of &&
          member.is_a?(RBS::AST::Members::MethodDefinition) && @calls.signature_paths.include?(member.location&.buffer&.name.to_s) &&
          member.overloads.one? && (signature = member.overloads.first&.method_type) && !signature.block && signature.type_params.empty?
        return refuse("no unique public signature for #{@target}", "choose a project method without overrides, overloads, type parameters or a block")
      end
      member
    end

    # A second Ruby body or a subclass may introduce a different method
    # even if its signature does not mention the new names.
    def definition #: [String, Prism::DefNode]?
      owner = @target.owner
      bodies = [] #: Array[[String, Prism::ClassNode]]
      fix = "choose a single class body with static method lookup and public definitions"
      @source.ruby_paths.each do |path|
        return refuse("cannot parse #{path}", "fix the Ruby syntax first") unless @source.tree(path).success?
        @source.each_visit(path) do |visit|
          node = visit.node
          case node
          when Prism::ClassNode
            name = node.constant_path.slice
            prefix = visit.owner == "::Object" ? "::" : "#{visit.owner}::"
            bodies << [path, node] if (name.start_with?("::") ? name : prefix + name) == owner
            if node.superclass&.slice.to_s.split("::").last == owner.split("::").last
              return refuse("a Ruby subclass in #{path} can intercept the new methods", fix)
            end
          when Prism::DefNode
            if visit.owner == owner && node.name.to_s == @target.name && visit.scopes.any?
              return refuse("#{path} has a nested definition of #{@target.name}", fix)
            end
            if @names.include?(node.name.to_s) && (visit.owner == owner || visit.singleton || node.receiver)
              return refuse("#{path} defines #{node.name}", "choose an unused name")
            end
            if visit.owner == owner && %i[method_missing respond_to_missing?].include?(node.name)
              return refuse("#{owner} uses #{node.name}", fix)
            end
          when Prism::SuperNode, Prism::ForwardingSuperNode
            scope = visit.scopes.first
            if visit.owner == owner && scope.is_a?(Prism::DefNode) && scope.name.to_s == @target.name
              return refuse("#{@target} calls super", fix)
            end
          when Prism::CallNode
            if hazard?(visit, node)
              return refuse("#{path}:#{node.location.start_line} uses #{node.name}, which can change dispatch or visibility", fix)
            end
          when Prism::AliasMethodNode, Prism::UndefNode
            return refuse("#{owner} aliases or removes methods", fix) if visit.owner == owner
          end
        end
      end
      pair = bodies.first
      return refuse("#{owner} has no single Ruby body", fix) unless bodies.one? && pair
      path, body = pair
      statements = body.body
      unless (@calls.ruby_paths - @calls.untyped_paths).include?(path) && !body.superclass && statements.is_a?(Prism::StatementsNode)
        return refuse("#{owner} has no checked, independent implementation", fix)
      end
      found = nil #: Prism::DefNode?
      hidden = false
      statements.body.each do |node|
        if node.is_a?(Prism::CallNode) && !node.receiver && !node.arguments && %i[private protected public].include?(node.name)
          hidden = node.name != :public
        elsif node.is_a?(Prism::DefNode) && !node.receiver && node.name.to_s == @target.name
          return refuse("#{@target} is hidden or defined twice", fix) if hidden || found
          found = node
        end
      end
      found ? [path, found] : refuse("no public def for #{@target}", fix)
    end

    # @rbs visit: Source::Visit
    # @rbs node: Prism::CallNode
    def hazard?(visit, node) #: bool
      return true if %i[using refine].include?(node.name) || @names.include?(node.name.to_s)
      args = Array(node.arguments&.arguments)
      owner = @target.owner.split("::").last
      if node.name == :new && node.receiver&.slice == "Class" && args.first&.slice.to_s.split("::").last == owner
        return true
      end
      if %i[send __send__ public_send method public_method respond_to?].include?(node.name)
        key = args.first
        related = visit.owner == @target.owner || node.receiver&.slice.to_s.split("::").last == owner
        if key.is_a?(Prism::SymbolNode) || key.is_a?(Prism::StringNode)
          return @names.include?(key.unescaped) || (related && %w[define_method alias_method private protected prepend include].include?(key.unescaped))
        end
        return related
      end
      return false unless visit.owner == @target.owner || node.receiver&.slice.to_s.split("::").last == owner
      return true if %i[include prepend extend class_eval instance_eval module_eval define_method define_singleton_method alias_method].include?(node.name)
      return false unless %i[private protected attr attr_reader attr_accessor attr_writer].include?(node.name)
      args.any? do |arg|
        case arg
        when Prism::SymbolNode, Prism::StringNode then [@target.name, *@names].include?(arg.unescaped)
        else true
        end
      end
    end

    # Match both ends, since a receiver chain can contain the same
    # message twice at a single starting column.
    # @rbs arity: Integer
    def sites(arity) #: void
      @source.ruby_paths.each do |path|
        @source.each_visit(path) do |visit|
          node = visit.node
          next unless node.is_a?(Prism::CallNode) && node.name.to_s == @target.name
          loc = node.location
          hits = @calls.named(@target.name).select do |call|
            call.path == path && call.line == loc.start_line && call.column == loc.start_character_column &&
              call.data.dig("end", "line") == loc.end_line && call.data.dig("end", "column") == loc.end_character_column
          end
          call = hits.first
          args = Array(node.arguments&.arguments)
          flag = args[@index]
          message = node.message_loc
          place = { path: path, line: loc.start_line, column: loc.start_character_column + 1 } #: Hash[Symbol, untyped]
          reason = if !hits.one? || !call || call.kind != "typed" || call.decls.empty?
            "no unique typed declaration"
          elsif call.decls != [@target.to_s]
            "reaches #{call.decls.join(', ')}"
          elsif !flag.is_a?(Prism::TrueNode) && !flag.is_a?(Prism::FalseNode)
            "flag is not a true or false literal"
          elsif !message || !node.opening_loc || !node.closing_loc || node.block || node.safe_navigation? ||
              loc.start_line != loc.end_line || args.size != arity || args.any? { _1.is_a?(Prism::SplatNode) || _1.is_a?(Prism::KeywordHashNode) || _1.is_a?(Prism::ForwardingArgumentsNode) } ||
              @changes.any? { _1.path == path && _1.from <= loc.start_offset && loc.start_offset < _1.to }
            "expected one ordinary parenthesized call without a block, splat or overlapping replacement"
          end
          if reason
            records << { excluded: place.merge(reason: reason) }
          elsif call && message && flag
            name = @names.fetch(flag.is_a?(Prism::TrueNode) ? 0 : 1)
            prefix = node.slice.byteslice(0, message.start_offset - loc.start_offset)
            rest = args.map(&:slice)
            rest.delete_at(@index)
            to = "#{prefix}#{name}(#{rest.join(', ')})"
            @changes << Rename::Edit.new(path: path, from: loc.start_offset, to: loc.end_offset, text: to, why: "call")
            @selected[call.data.object_id] = name
            @candidates << { candidate: place.merge(from: node.slice, to: to) }
          end
        end
      end
    end

    # Insert immediately after the public member so the wrappers inherit
    # the same visibility. Keep line shifts for diagnostics as well as calls.
    # @rbs path: String
    # @rbs line: Integer
    # @rbs column: Integer
    # @rbs entries: Array[String]
    def insert(path, line, column, entries) #: bool?
      lines = @source.text(path).lines
      at = lines.take(line).sum(&:bytesize)
      return refuse("no complete declaration line at #{path}:#{line}", "put the declaration on its own line") unless lines[line - 1]&.end_with?("\n")
      text = entries.map { "#{' ' * column}#{_1}\n" }.join
      @changes << Rename::Edit.new(path: path, from: at, to: at, text: text, why: "wrapper")
      @shifts << [path, line + 1, entries.size]
      true
    end

    # Check both added sends independently. Compare everything else with
    # only the selected names and their reached declarations substituted.
    # @rbs path: String
    # @rbs first: Integer
    # @rbs returns: String
    def verified?(path, first, returns) #: bool
      overrides = {} #: Hash[String, String]
      @changes.group_by(&:path).each do |file, edits|
        out = @source.text(file).dup
        edits.sort_by { [_1.from, _1.to] }.reverse_each { |e| out[e.from...e.to] = e.text.b }
        overrides[file] = out.force_encoding(Encoding::UTF_8)
      end
      after = SteepCalls.new(@source.root, overrides: overrides).calls
      inner = after.each_call.select { _1.path == path && _1.line.between?(first, first + 1) }
      return false unless inner.map(&:line) == [first, first + 1] && inner.all? do |call|
        call.kind == "typed" && call.decls == [@target.to_s] && call.receiver_type == "self" && call.data["return_type"] == returns
      end
      expected = @calls.files.map do |file|
        calls = Array(file["calls"]) #: Array[Hash[String, untyped]]
        file.merge("calls" => calls.map do |data|
          name = @selected.fetch(data.object_id, nil)
          name ? data.merge("method_name" => name, "method_decls" => ["#{@target.owner}##{name}"]) : data
        end)
      end
      actual = after.files.map do |file|
        if file["path"] == path
          file.merge("calls" => Array(file["calls"]).reject { |data| inner.any? { _1.data.equal?(data) } })
        else
          file
        end
      end
      Calls.new({ "files" => expected }).differences(Calls.new({ "files" => actual }), @shifts).empty?
    end
  end
end
