# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # Two overloads may become a union at one position only. At two
  # positions independent unions would admit combinations neither accepts.
  class UnifyOverloads
    # @rbs @before: Calls
    # @rbs @source: Source
    # @rbs @target: Target
    # @rbs @expected: RBS::MethodType?
    # @rbs @body: [String, Prism::Location]?
    # @rbs @types: Array[String]?

    attr_reader :edits #: Array[Rename::Edit]
    attr_reader :blockers #: Array[Rename::Blocker]

    # @rbs calls: Calls
    # @rbs source: Source
    # @rbs target: Target
    # @rbs steep: SteepCalls
    def initialize(calls, source, target, steep) #: void
      @before = calls
      @source = source
      @target = target
      @edits = []
      @blockers = []
      hierarchy = Hierarchy.load(calls, source.root)
      env = hierarchy.env
      member = declaration(env)
      loc = member&.location
      unless member && loc && calls.signature_paths.include?(loc.buffer.name.to_s)
        return refuse("", 0, "#{target} has no single project declaration", "choose an instance method in one checked RBS class")
      end
      path = loc.buffer.name.to_s
      line = loc.start_line
      if (calls.signature_paths - env.each_rbs_source.map { _1.buffer.name.to_s }).any? || calls.untyped_paths.any?
        return refuse(path, line, "Steep could not check the whole project", "check all signatures and Ruby files in one target")
      end
      if path.split("/").include?("generated") || source.text(path).match?(/^#\s*(?:generated|auto-generated|do not edit)\b/i)
        return refuse(path, line, "a generator owns this signature", "change the generator input instead")
      end
      if source.project_files.any? { _1.end_with?(".gemspec") } && path.start_with?("sig/")
        return refuse(path, line, "a gem may publish #{target}", "keep published overloads")
      end
      if calls.signature_diagnostics.any? { |file, _| file == path }
        return refuse(path, line, "the signature file has diagnostics", "correct its RBS before merging overloads")
      end
      if target.name == "initialize" || !hierarchy.private?(target, [target.owner])
        return refuse(path, line, "a union can broaden a public contract", "choose a private helper that is not a constructor")
      end
      if hierarchy.family(target).size != 1 || hierarchy.hidden(target).any? || hierarchy.below(target.owner).any?
        return refuse(path, line, "#{target} participates in inheritance", "choose a helper without overrides or subclasses")
      end
      unless member.overloads.size == 2 && !member.overloading?
        return refuse(path, line, "#{target} does not have exactly two local overloads", "keep additional or inherited alternatives")
      end
      unless member.annotations.empty? && !member.comment && member.overloads.all? { _1.annotations.empty? } &&
          loc.end_line == line + 1 && source.text(path).lines[line - 1, 2]&.join&.strip == loc.source.b && !loc.source.include?("#")
        return refuse(path, line, "the overloads are annotated, commented or not adjacent", "choose two standalone consecutive lines without documentation")
      end
      replacement = merge(member, path, line) or return
      body = private_body
      @body = body
      unless body && (@types = steep.body_types(body[0], body[1]))
        return refuse(path, line, "Steep needs one private Ruby definition of #{target}", "use a checked private def in its class")
      end
      first = member.overloads.fetch(0).method_type.location or return refuse(path, line, "missing method type location", "use handwritten RBS")
      from = source.offset(path, first.start_line, first.start_column)
      to = source.offset(path, loc.end_line, loc.end_column)
      edits << Rename::Edit.new(path: path, from: from, to: to, text: replacement, why: "signature")
    end

    def ok? #: bool
      blockers.empty?
    end

    def write #: Hash[String, String]
      edit = edits.fetch(0)
      file = File.join(@source.root, edit.path)
      original = @source.text(edit.path)
      out = original.dup
      out[edit.from...edit.to] = edit.text.b
      begin
        File.binwrite(file, out)
      rescue StandardError
        File.binwrite(file, original)
        raise
      end
      { edit.path => original }
    end

    # Ruby positions stay fixed. An existing union argument may now
    # typecheck, so a *lost* diagnostic is a difference too.
    # @rbs after: Calls
    # @rbs steep: SteepCalls
    def differences(after, steep) #: Array[[String, Integer, Integer]]
      a = keys(@before)
      b = keys(after)
      changes = (a.keys | b.keys).filter_map { |k| [k, a[k].to_i, b[k].to_i] unless a[k] == b[k] } #: Array[[String, Integer, Integer]]
      unless after.env && declaration(after.env)&.overloads&.map(&:method_type) == [@expected]
        changes << ["signature of #{@target}", 1, 0]
      end
      body = @body
      unless body && steep.body_types(body[0], body[1]) == @types
        changes << ["inferred types in #{@target}", 1, 0]
      end
      changes
    end

    private

    # Include both ends of the call so repeated names on one line
    # cannot trade types unnoticed.
    # @rbs calls: Calls
    def keys(calls) #: Hash[String, Integer]
      list = calls.each_call.map do |c|
        [c.path, c.line, c.column, c.data["end"], c.name, c.kind, c.receiver_type, c.data["return_type"], c.decls.sort].to_s
      end
      list += calls.diagnostics.map { |path, d| [path, d].to_s }
      list += calls.untyped_paths
      list.map { _1.gsub(/\b([A-Z][A-Za-z_]*)\(\d+\)/, '\1(_)') }.tally
    end

    # @rbs path: String
    # @rbs line: Integer
    # @rbs reason: String
    # @rbs fix: String
    def refuse(path, line, reason, fix) #: nil
      blockers << Rename::Blocker.new(path: path, line: line, reason: reason, fix: fix)
      nil
    end

    # @rbs env: RBS::Environment
    def declaration(env) #: RBS::AST::Members::MethodDefinition?
      return unless @target.kind == :instance
      entry = env.class_decls[RBS::TypeName.parse(@target.owner)]
      return unless entry.is_a?(RBS::Environment::ClassEntry) && entry.context_decls.size == 1
      decl = entry.primary_decl
      return unless decl.is_a?(RBS::AST::Declarations::Class) && decl.type_params.empty?
      methods = decl.members.select do |m|
        return if m.is_a?(RBS::AST::Members::Alias) && m.old_name.to_s == @target.name
        m.is_a?(RBS::AST::Members::MethodDefinition) && m.kind == :instance && m.name.to_s == @target.name
      end
      first = methods.first
      first if methods.size == 1 && first.is_a?(RBS::AST::Members::MethodDefinition)
    end

    # @rbs method: RBS::MethodType
    def positional(method) #: RBS::Types::Function?
      type = method.type
      return unless type.is_a?(RBS::Types::Function) && method.type_params.empty? && !method.block
      return if type.has_keyword? || type.rest_positionals || type.optional_positionals.any? || type.trailing_positionals.any? || type.forwarding?
      type if method.each_type.all? do |part|
        part.is_a?(RBS::Types::ClassInstance) && part.name.absolute? && part.args.empty? &&
          @before.env&.class_decls&.dig(part.name)&.type_params&.empty?
      end
    end

    # Compare resolved types, but retain the first line's original spelling.
    # @rbs member: RBS::AST::Members::MethodDefinition
    # @rbs path: String
    # @rbs line: Integer
    def merge(member, path, line) #: String?
      first = member.overloads.fetch(0).method_type
      left = positional(first)
      right = positional(member.overloads.fetch(1).method_type)
      unless left && right
        return refuse(path, line, "the overloads need concrete types and required positional arguments", "choose plain class types without generics, untyped, blocks or keywords")
      end
      a = left.required_positionals
      b = right.required_positionals
      unless left.return_type == right.return_type && a.map(&:name) == b.map(&:name)
        return refuse(path, line, "parameter names, arity or return types differ", "keep overloads that relate inputs to results")
      end
      slots = a.each_index.select { |i| a.fetch(i).type != b.fetch(i).type }
      unless slots.size == 1
        return refuse(path, line, "#{slots.size} argument types differ", "choose exactly one difference to preserve correlations between arguments")
      end
      i = slots.fetch(0)
      x = a.fetch(i)
      y = b.fetch(i)
      loc = first.location
      left_loc = x.type.location
      right_loc = y.type.location
      unless loc && left_loc && right_loc
        return refuse(path, line, "the type has no source position", "use handwritten RBS")
      end
      params = a.dup
      union = RBS::Types::Union.new(types: [x.type, y.type], location: nil)
      params[i] = x.map_type { union }
      @expected = first.update(type: left.update(required_positionals: params))
      text = loc.source.dup
      replacement = "#{left_loc.source} | #{right_loc.source}"
      text[(left_loc.start_pos - loc.start_pos)...(left_loc.end_pos - loc.start_pos)] = x.name ? "(#{replacement})" : replacement
      text
    end

    # A private RBS declaration alone cannot establish Ruby visibility.
    # Accept a direct private def or a def below a visibility marker.
    def private_body #: [String, Prism::Location]?
      found = nil #: [String, Prism::Location]?
      definitions = 0
      @source.ruby_paths.each do |path|
        @source.each_visit(path) do |visit|
          node = visit.node
          if visit.owner == @target.owner && !visit.singleton
            definitions += 1 if node.is_a?(Prism::DefNode) && !node.receiver && node.name.to_s == @target.name
            if node.is_a?(Prism::CallNode) && %i[public protected alias_method define_method].include?(node.name)
              return if node.arguments&.arguments&.any? { (_1.is_a?(Prism::SymbolNode) || _1.is_a?(Prism::StringNode)) && _1.unescaped == @target.name }
            end
          end
          next unless node.is_a?(Prism::ClassNode) && node.body.is_a?(Prism::StatementsNode)
          hidden = false
          node.body.body.each do |statement|
            if statement.is_a?(Prism::CallNode) && !statement.receiver && %i[private protected public].include?(statement.name)
              if !statement.arguments
                hidden = statement.name == :private
                next
              end
              definition = statement.arguments.arguments.first
              private_def = statement.name == :private
            else
              definition = statement
              private_def = hidden
            end
            next unless definition.is_a?(Prism::DefNode) && !definition.receiver && definition.name.to_s == @target.name
            next unless @source.visits_at(path, definition.location.start_offset).any? { _1.node == definition && _1.owner == @target.owner }
            return unless private_def && !found && @before.ruby_paths.include?(path)
            found = [path, definition.location]
          end
        end
      end
      found if definitions == 1
    end
  end
end
