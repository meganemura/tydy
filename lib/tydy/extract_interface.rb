# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # Suggest a structural contract for a parameter used only as a receiver.
  # Adopting it would change which declarations refs and rename follow, so
  # report those sites and never write the suggestion.
  class ExtractInterface
    # @rbs @calls: Calls
    # @rbs @source: Source
    # @rbs @env: RBS::Environment
    # @rbs @builder: RBS::DefinitionBuilder
    # @rbs @target: Target
    # @rbs @param: Symbol
    # @rbs @name: RBS::TypeName
    # @rbs @path: String
    # @rbs @required: Hash[Symbol, RBS::MethodType]

    attr_reader :blockers #: Array[Rename::Blocker]
    attr_reader :mappings #: Array[Hash[Symbol, untyped]]
    attr_reader :candidate #: Hash[Symbol, untyped]?

    # @rbs calls: Calls
    # @rbs source: Source
    # @rbs target: Target
    # @rbs param: String
    # @rbs name: String
    def initialize(calls, source, target, param:, name:) #: void
      raise ArgumentError, "expected a top-level RBS interface name like _Title" unless name.match?(/\A_[A-Z]\w*\z/)
      @calls = calls
      @source = source
      @env = Hierarchy.load(calls, source.root).env
      @builder = RBS::DefinitionBuilder.new(env: @env)
      @target = target
      @param = param.to_sym
      @name = RBS::TypeName.parse(name).absolute!
      @path = ""
      @blockers = []
      @mappings = []
      @required = {}
      plan
    rescue RBS::BaseError => e
      refuse(0, e.message, "correct the signatures in this target")
    end

    private

    # @rbs line: Integer
    # @rbs reason: String
    # @rbs fix: String
    def refuse(line, reason, fix) #: nil
      blockers << Rename::Blocker.new(path: @path, line: line, reason: reason, fix: fix)
      nil
    end

    def plan #: void
      if @env.interface_decls.key?(@name)
        return refuse(0, "#{@name} already exists", "choose a fresh interface name")
      end
      definition = find_def or return
      line = definition.location.start_line
      params = definition.parameters
      index = params&.requireds&.index { _1.is_a?(Prism::RequiredParameterNode) && _1.name == @param }
      unless params && index && params.compact_child_nodes == params.requireds && params.requireds.all? { _1.is_a?(Prism::RequiredParameterNode) }
        return refuse(line, "#{@param} is not one of a fixed list of positional parameters", "choose a method with required positional parameters only")
      end
      owner = RBS::TypeName.parse(@target.owner)
      method = @builder.build_instance(owner).methods[@target.name.to_sym] if @env.class_decls.key?(owner)
      signature = method&.method_types&.first
      fn = signature&.type
      unless method && method.defined_in == owner && method.method_types.one? && signature &&
          project?(signature) && fn.is_a?(RBS::Types::Function) && fixed?(signature) && fn.required_positionals.size == params.requireds.size
        return refuse(line, "#{@target} needs a single concrete project signature", "choose a locally declared method without overloads, blocks or rest parameters")
      end
      original = fn.required_positionals.fetch(index)
      type = original.type
      unless type.is_a?(RBS::Types::ClassInstance) && @env.class_decls[type.name].is_a?(RBS::Environment::ClassEntry)
        return refuse(line, "#{@param} has no concrete class", "declare the parameter as one project class")
      end
      walk(definition.body, nil, type) if definition.body
      return if blockers.any?
      if @required.empty?
        return refuse(line, "#{@param} has no observed operations", "choose a parameter used as a method receiver")
      end
      if @calls.diagnostics.any? { |path, d| path == @path && (line..definition.location.end_line).cover?(d.dig("start", "line").to_i) }
        return refuse(line, "#{@target} has diagnostics", "resolve the method's type errors before extracting a contract")
      end
      args = fn.required_positionals.dup
      args[index] = original.map_type { RBS::Types::Interface.new(name: @name, args: [], location: nil) }
      proposed = signature.update(type: fn.update(required_positionals: args))
      members = @required.map { |name, sig| "  def #{name}: #{sig}" }
      interface = ["interface #{@name.name}", *members, "end"].join("\n")
      RBS::Parser.parse_signature(interface)
      @candidate = { from: type.to_s, to: @name.to_s, signature: proposed.to_s, interface: interface,
                     exact_matches: [type.to_s, *matching_classes(type.name)] }
    end

    def find_def #: Prism::DefNode?
      defs = [] #: Array[Prism::DefNode]
      @source.ruby_paths.each do |path|
        next unless @target.kind == :instance && @source.text(path).include?(@target.name)
        @source.each_visit(path) do |visit|
          node = visit.node
          next unless visit.owner == @target.owner && !visit.singleton && node.is_a?(Prism::DefNode) && !node.receiver && node.name.to_s == @target.name
          @path = path
          defs << node
        end
      end
      unless defs.one? && @calls.ruby_paths.include?(@path) && !@calls.untyped_paths.include?(@path) && @source.tree(@path).success?
        return refuse(0, "#{@target} needs one checked Ruby definition", "choose an instance method in a file Steep checks")
      end
      defs.first
    end

    # A parameter read below the receiver is different from using it as
    # an argument, even within the same call. Visit every child separately.
    # @rbs node: Prism::Node
    # @rbs parent: Prism::Node?
    # @rbs type: RBS::Types::ClassInstance
    def walk(node, parent, type) #: void
      line = node.location.start_line
      case node
      when Prism::LocalVariableReadNode
        return unless node.name == @param
        unless parent.is_a?(Prism::CallNode) && parent.receiver.equal?(node) && !parent.safe_navigation? && !parent.block
          return refuse(line, "#{@param} escapes or is not a direct receiver", "avoid returning, storing, testing or passing the object")
        end
        operation(parent, type)
      when Prism::LocalVariableWriteNode, Prism::LocalVariableTargetNode, Prism::LocalVariableAndWriteNode,
           Prism::LocalVariableOrWriteNode, Prism::LocalVariableOperatorWriteNode
        return refuse(line, "#{@param} is reassigned", "use a separate local variable") if node.name == @param
      when Prism::BlockNode, Prism::LambdaNode, Prism::DefNode, Prism::ForwardingSuperNode, Prism::DefinedNode
        return refuse(line, "another scope or implicit use may capture #{@param}", "choose a body without closures, nested defs, defined? or implicit forwarding")
      when Prism::CallNode
        if %i[binding eval local_variable_get local_variable_set].include?(node.name)
          return refuse(line, "#{node.name} may access #{@param} indirectly", "make each parameter use explicit")
        end
      end
      node.compact_child_nodes.each { |child| walk(child, node, type) }
    end

    # @rbs node: Prism::CallNode
    # @rbs type: RBS::Types::ClassInstance
    def operation(node, type) #: void
      loc = node.location
      line = loc.start_line
      name = node.name
      definition = @builder.build_instance(type.name)
      method = definition.methods[name]
      if !method || method.accessibility != :public || method.defined_in != type.name || !method.method_types.one? ||
          definition.type_params.size != type.args.size || !name.to_s.match?(/\A[a-z_]\w*[!?]?\z/) ||
          %i[is_a? kind_of? instance_of? class send public_send __send__ respond_to? method].include?(name)
        return refuse(line, "#{type}##{name} is not one directly declared public operation", "avoid type tests, reflection, inherited methods and overloads")
      end
      signature = method.method_types.fetch(0).sub(RBS::Substitution.build(definition.type_params, type.args))
      unless project?(signature) && fixed?(signature)
        return refuse(line, "#{type}##{name} has no fixed project signature", "choose project methods without self types, unbound variables, untyped, rest arguments or blocks")
      end
      calls = @calls.named(name.to_s).select do |call|
        call.path == @path && call.line == line && call.data.dig("end", "line") == loc.end_line &&
          @source.offset(@path, line, call.column) == loc.start_offset &&
          @source.offset(@path, loc.end_line, call.data.dig("end", "column").to_i) == loc.end_offset
      end
      call = calls.first
      from = "#{type.name}##{name}"
      unless calls.one? && call && call.kind == "typed" && call.receiver_type == type.to_s && call.decls == [from] && call.data["return_type"] == signature.type.return_type.to_s
        return refuse(line, "Steep could not verify #{from} on #{type}", "use a direct call with a single receiver and result type")
      end
      @required[name] = signature
      mappings << { path: @path, line: line, column: call.column + 1, from: from, to: "#{@name}##{name}", signature: signature.to_s }
    end

    # @rbs signature: RBS::MethodType
    def project?(signature) #: bool
      @calls.signature_paths.include?(signature.location&.buffer&.name.to_s)
    end

    # @rbs signature: RBS::MethodType
    def fixed?(signature) #: bool
      fn = signature.type
      fn.is_a?(RBS::Types::Function) && !signature.block && signature.type_params.empty? &&
        !fn.has_keyword? && !fn.forwarding? && !fn.rest_positionals && fn.optional_positionals.empty? &&
        fn.trailing_positionals.empty? && signature.each_type.all? { concrete?(_1) }
    end

    # @rbs type: RBS::Types::t
    def concrete?(type) #: bool
      case type
      when RBS::Types::ClassInstance
        type.name.absolute? && @env.class_decls[type.name]&.type_params&.size == type.args.size && type.args.all? { concrete?(_1) }
      when RBS::Types::Bases::Bool, RBS::Types::Bases::Void, RBS::Types::Bases::Nil
        true
      else
        false
      end
    end

    # Identical public method types suffice to prove structural subtyping.
    # This deliberately omits other valid matches through variance.
    # @rbs original: RBS::TypeName
    def matching_classes(original) #: Array[String]
      @env.class_decls.filter_map do |name, entry|
        next unless entry.is_a?(RBS::Environment::ClassEntry) && name != original && entry.type_params.empty?
        next unless entry.each_decl.any? { @calls.signature_paths.include?(_1.location&.buffer&.name.to_s) }
        definition = @builder.build_instance(name)
        matches = @required.all? do |key, signature|
          method = definition.methods[key]
          method && method.accessibility == :public && method.method_types == [signature]
        end
        name.to_s if matches
      end.sort
    end
  end
end
