# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # A class method whose first argument becomes its receiver. Removing a
  # constant lookup and changing self are safe only under separate checks.
  class Instance < Plan
    # @rbs @types: SteepCalls
    # @rbs @param: String
    # @rbs @expected: RBS::MethodType?
    # @rbs @params: Array[String]
    # @rbs @reads: Array[Integer]

    # @rbs rename: Rename
    # @rbs source: Source
    # @rbs hierarchy: Hierarchy
    # @rbs types: SteepCalls
    # @rbs param: String
    def initialize(rename, source, hierarchy, types:, param:) #: void
      super(rename, source, hierarchy)
      @types = types
      @param = param
      @expected = nil
      @params = []
      @reads = []
      plan
      @blockers = @blockers.uniq
    end

    # No lines move. At calls only the destination and receiver change.
    # A call on the former parameter inside the method now has type self.
    # @rbs after: Calls
    def differences(after) #: Array[[String, Integer, Integer]]
      files = @rename.calls.files.map do |file|
        if file["path"] == @def_path
          records = Array(file["calls"]) #: Array[Hash[String, untyped]]
          file.merge("calls" => records.map do |data|
            call = Calls::Call.new(@def_path, data)
            if call.decls == [target.to_s]
              data.merge("method_decls" => [destination.to_s], "receiver_type" => target.owner)
            elsif call.receiver_type == target.owner && @reads.include?(@source.offset(@def_path, call.line, call.column))
              data.merge("receiver_type" => "self")
            else
              data
            end
          end)
        else
          file
        end
      end
      changes = Calls.new({ "files" => files }).differences(after, [])
      if changes.empty? && !defined_after?(after)
        changes << ["expected the public definition and signature of #{destination} in place of #{target}", 1, 0]
      end
      changes
    end

    private

    def destination #: Target
      Target.new(target.owner, target.name, :instance)
    end

    def plan #: void
      unless target.kind == :singleton && target.owner.match?(/\A::[A-Z]\w*\z/) && target.name.match?(/\A[a-z_]\w*[!?]?\z/)
        return refuse("", 0, "instance needs a class method", "choose a method such as Money.price_tag on a top-level class")
      end
      if @source.project_files.any? { _1.end_with?(".gemspec") }
        return refuse("", 0, "a gem may publish #{target}", "keep the public class method for external callers")
      end
      if @hierarchy.answers?(target.owner, :instance, target.name)
        return refuse("", 0, "#{destination} already exists or is inherited", "choose an unused instance method name")
      end
      return unless parameter_change?
      definition = @def or return
      line = definition.location.start_line
      params = definition.parameters
      unless definition.receiver.is_a?(Prism::SelfNode) && definition.lparen_loc && definition.rparen_loc &&
          params && params.compact_child_nodes.all? { _1.is_a?(Prism::RequiredParameterNode) } &&
          params.requireds.first&.slice == @param && definition.rparen_loc.start_line == line
        return refuse(@def_path, line, "#{@param} must be the first required argument of def self.#{target.name}", "use a one-line header with plain positional parameters")
      end
      # A recursive call can overlap the replacement of the parameter
      # inside that very call, and may recurse on a different instance.
      if calls.any? { _1.path == @def_path && _1.from.between?(definition.location.start_offset, definition.location.end_offset) }
        return refuse(@def_path, line, "the method calls itself", "choose a nonrecursive class method")
      end
      @params = params.requireds.drop(1).map(&:slice)
      return unless isolated?(definition) && signature && body(definition)
      from = definition.receiver.location.start_offset
      edit(@def_path, from, definition.rparen_loc.end_offset, "#{target.name}(#{@params.join(', ')})", "def")
      calls.each { redirect(_1) }
      if ok?
        assumptions << Rename::Assumption.new(path: @def_path, line: line, reason: "all callers of #{target} are in this application")
      end
    end

    # A direct definition in one class body avoids both visibility
    # changes and inheritance dispatch. A second body can install methods
    # without declaring them in RBS.
    # @rbs definition: Prism::DefNode
    def isolated?(definition) #: bool?
      line = definition.location.start_line
      fix = "choose a plain application class with no subclasses or mixins"
      entry = @hierarchy.env.class_decls[RBS::TypeName.parse(target.owner)]
      decls = entry&.each_decl&.to_a
      decl = decls&.first
      unless decls && decls.size == 1 && decl.is_a?(RBS::AST::Declarations::Class) && !decl.super_class &&
          decl.type_params.empty? && @hierarchy.below(target.owner).empty? && !@hierarchy.private?(target, [target.owner]) &&
          !decl.members.any? { _1.is_a?(RBS::AST::Members::Include) || _1.is_a?(RBS::AST::Members::Prepend) || _1.is_a?(RBS::AST::Members::Extend) }
        return refuse(@def_path, line, "#{target} must be public and independent of the hierarchy", fix)
      end
      if !@rename.calls.ruby_paths.include?(@def_path) || @rename.calls.untyped_paths.include?(@def_path) ||
          @rename.calls.diagnostics.any? { |p, _| p == @def_path } || !@rename.calls.signature_diagnostics.empty? ||
          @source.text(@def_path).match?(/^\s*#\s*(?:@rbs|:|rbs_inline: enabled)/)
        return refuse(@def_path, line, "the file has diagnostics or inline types", "fix diagnostics and choose a method with only handwritten RBS")
      end
      owner = target.owner.delete_prefix("::")
      bodies = [] #: Array[Prism::ClassNode]
      @source.ruby_paths.each do |path|
        return refuse(path, 0, "Ruby could not be parsed", "fix the syntax first") unless @source.tree(path).success?
        @source.each_visit(path) do |visit|
          node = visit.node
          at = node.location.start_line
          case node
          when Prism::ClassNode
            if node.superclass&.slice.to_s.split("::").last == owner
              return refuse(path, at, "a subclass can change dispatch", fix)
            end
            next unless node.constant_path.slice.split("::").last == owner
            unless path == @def_path && visit.owner == "::Object" && visit.scopes.empty? && !node.superclass
              return refuse(path, at, "#{target.owner} has another or inherited body", fix)
            end
            bodies << node
          when Prism::DefNode
            if node.name == :const_missing
              return refuse(path, at, "const_missing can change constant lookup", "use a class loaded without hooks")
            end
            if node != definition && node.name.to_s == target.name && (visit.owner == target.owner || node.receiver && !node.receiver.is_a?(Prism::SelfNode))
              return refuse(path, at, "another def may answer #{target.name}", "remove the competing definition first")
            end
          when Prism::CallNode
            if %i[autoload const_missing remove_const const_set using refine class_eval module_eval define_singleton_method].include?(node.name) ||
                (node.name == :new && node.receiver&.slice == "Class" && node.arguments&.arguments&.first&.slice == owner)
              return refuse(path, at, "#{node.name} can change constant lookup or dispatch", "choose a project with static loading and method definitions")
            end
          when Prism::ConstantWriteNode, Prism::ConstantPathWriteNode
            name = node.is_a?(Prism::ConstantWriteNode) ? node.name.to_s : node.target.slice.split("::").last
            if name == owner || node.value.slice.split("::").last == owner
              return refuse(path, at, "#{owner} may be replaced or aliased", "keep a single class definition")
            end
          end
        end
      end
      statements = bodies.first&.body
      unless bodies.size == 1 && statements.is_a?(Prism::StatementsNode) && statements.body.include?(definition) &&
          statements.body.all? { _1.is_a?(Prism::DefNode) }
        return refuse(@def_path, line, "the class may change method visibility or dispatch", "use one class body containing only public definitions")
      end
      true
    end

    def signature #: bool?
      line = signature_lines&.first or return
      path, start, stop, text = line
      member = member_at(path, start)
      type = member&.overloads&.first&.method_type
      fn = type&.type
      fix = "declare one public class method taking #{target.owner} first in handwritten RBS"
      unless member && member.kind == :singleton && member.overloads.size == 1 && type && !type.block && type.type_params.empty? &&
          fn.is_a?(RBS::Types::Function) && fn.required_positionals.size == @params.size + 1 &&
          fn.required_positionals.first&.type.to_s == target.owner && fn.optional_positionals.empty? && !fn.rest_positionals &&
          fn.trailing_positionals.empty? && fn.required_keywords.empty? && fn.optional_keywords.empty? && !fn.rest_keywords &&
          !type.to_s.match?(/\b(?:self|class|instance|untyped)\b/) && !path.split("/").include?("generated") &&
          !@source.text(path).match?(/^#.*(?:generated|do not edit)/i) && text.strip == member.location&.source
        return refuse(path, line_number(path, start), "the signature cannot become an instance method", fix)
      end
      @expected = type.update(type: fn.update(required_positionals: fn.required_positionals.drop(1)))
      edit(path, start, stop, "#{text[/\A[ \t]*/]}def #{target.name}: #{@expected}#{text[/\r?\n\z/]}", "signature")
      true
    end

    # @rbs definition: Prism::DefNode
    def body(definition) #: bool?
      stack = [] #: Array[Prism::Node]
      root = definition.body
      stack << root if root
      while (node = stack.pop)
        line = node.location.start_line
        case node
        when Prism::LocalVariableReadNode
          if node.name.to_s == @param
            @reads << node.location.start_offset
            edit(@def_path, node.location.start_offset, node.location.end_offset, "self", "read")
          end
        when Prism::LocalVariableWriteNode, Prism::LocalVariableTargetNode, Prism::LocalVariableOrWriteNode,
             Prism::LocalVariableAndWriteNode, Prism::LocalVariableOperatorWriteNode
          return refuse(@def_path, line, "the method assigns #{@param}", "use a separate local") if node.name.to_s == @param
        when Prism::CallNode
          if !node.receiver || node.block || node.safe_navigation? || %i[binding eval local_variables].include?(node.name)
            return refuse(@def_path, line, "the call depends on self, a block or safe navigation", "use explicit receivers and ordinary calls")
          end
        when Prism::SelfNode, Prism::SuperNode, Prism::ForwardingSuperNode, Prism::YieldNode, Prism::DefNode,
             Prism::BlockNode, Prism::LambdaNode, Prism::ImplicitNode, Prism::DefinedNode, Prism::ForwardingArgumentsNode
          return refuse(@def_path, line, "the method depends on its original context", "choose a method that reads only its arguments")
        else
          if node.type.to_s.match?(/\A(?:instance|class)_variable_/)
            return refuse(@def_path, line, "the method uses class state", "pass the state as an argument")
          end
        end
        stack.concat(node.compact_child_nodes)
      end
      true
    end

    # Keep the rest of the arguments byte for byte, including nested
    # calls. The constant lookup must be the only evaluation we remove.
    # @rbs found: Rename::Edit
    def redirect(found) #: void
      call = call_at(found)
      args = Array(call&.arguments&.arguments)
      first = args.first
      line = line_of(found)
      unless call && found.path == @def_path && call.receiver.is_a?(Prism::ConstantReadNode) &&
          call.receiver.slice == target.owner.delete_prefix("::") && call.opening_loc && call.closing_loc &&
          !call.safe_navigation? && !call.block && args.size == @params.size + 1 && first.is_a?(Prism::LocalVariableReadNode) &&
          args.none? { _1.is_a?(Prism::SplatNode) || _1.is_a?(Prism::KeywordHashNode) || _1.is_a?(Prism::ForwardingArgumentsNode) }
        return refuse(found.path, line, "the call must use a plain constant and a local as its first argument", "use #{target}(local, ...) in the definition file without a block")
      end
      loc = first.location
      if @types.type_at(found.path, loc.start_character_offset, loc.end_character_offset).to_s != target.owner
        return refuse(found.path, line, "the first local is not exactly #{target.owner}", "give the local a non-null class type")
      end
      stop = args[1]&.location&.start_offset || call.closing_loc&.start_offset or return
      start = call.location.start_offset
      if @source.text(found.path).byteslice(start, stop - start).to_s.match?(/[\n#]/)
        return refuse(found.path, line, "the call prefix spans lines or includes a comment", "put the receiver and first arguments on one line")
      end
      edit(found.path, start, stop, "#{first.slice}.#{target.name}(", "call")
    end

    # @rbs after: Calls
    def defined_after?(after) #: bool
      return false if after.untyped_paths.include?(@def_path) || !after.ruby_paths.include?(@def_path)
      hierarchy = Hierarchy.load(after, @source.root)
      return false if hierarchy.declares_itself?(target.owner, target) || hierarchy.private?(destination, [target.owner])
      entry = hierarchy.env.class_decls[RBS::TypeName.parse(target.owner)] or return false
      declared = entry.each_decl.any? do |decl|
        next false unless decl.respond_to?(:members)
        decl.members.any? do |member|
          member.is_a?(RBS::AST::Members::MethodDefinition) && member.kind == :instance &&
            member.name.to_s == target.name && member.overloads.map(&:method_type) == [@expected]
        end
      end
      return false unless declared
      source = Source.new(@source.root, after.ruby_paths)
      return false unless source.tree(@def_path).success?
      count = 0
      source.each_visit(@def_path) do |visit|
        node = visit.node
        next unless visit.owner == target.owner && node.is_a?(Prism::DefNode) && node.name.to_s == target.name
        return false if node.receiver || visit.singleton || Array(node.parameters&.requireds).map(&:slice) != @params
        count += 1
      end
      count == 1
    end
  end
end
