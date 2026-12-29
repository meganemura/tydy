# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # The calls JSON from Steep itself, in process, for a project without
  # scarp. It writes the fields tydy reads (docs/calls.md), from Steep's
  # type check service, which is not a public API, so this file is the one
  # place that touches it. scarp prints the same fields about 20 times faster.
  class SteepCalls
    # @rbs @root: String
    # @rbs @project: untyped
    # @rbs @service: untyped
    # @rbs @overrides: Hash[String, String]

    KINDS = {
      "Steep::TypeInference::MethodCall::Typed" => "typed",
      "Steep::TypeInference::MethodCall::Special" => "typed",
      "Steep::TypeInference::MethodCall::Untyped" => "untyped",
      "Steep::TypeInference::MethodCall::NoMethodError" => "no_method",
      "Steep::TypeInference::MethodCall::Error" => "error"
    }.freeze #: Hash[String, String]

    # @rbs root: String
    # @rbs type_arguments: bool
    def self.check(root, type_arguments: false) #: Calls
      require "steep"
      new(root).calls(type_arguments: type_arguments)
    end

    # @rbs root: String
    # @rbs overrides: Hash[String, String]
    def initialize(root, overrides: {}) #: void
      @overrides = overrides
      require "steep"
      require_relative "steep_joins"
      @root = File.expand_path(root)
      steepfile = File.join(@root, "Steepfile")
      raise Error, "there is no Steepfile in #{@root}" unless File.file?(steepfile)
      Steep.logger.level = ::Logger::FATAL
      @project = Steep::Project.new(steepfile_path: Pathname(steepfile))
      Steep::Project::DSL.parse(@project, File.read(steepfile, encoding: "UTF-8"), filename: steepfile)
      @service = Steep::Services::TypeCheckService.new(project: @project)
    end

    # @rbs type_arguments: bool
    def calls(type_arguments: false) #: Calls
      changes = {} #: Hash[Pathname, Array[untyped]]
      sources = [] #: Array[Pathname]
      signatures = [] #: Array[Pathname]
      Dir.glob("**/*.{rb,rbs}", base: @root).sort.each do |file|
        path = Pathname(file)
        source = @project.targets.any? { _1.possible_source_file?(path) }
        signature = @project.targets.any? { _1.possible_signature_file?(path) }
        next unless source || signature
        sources << path if source
        signatures << path if signature
        changes[path] = [Steep::Services::ContentChange.string(content(file))]
      end
      @service.update(changes: changes)
      files = sources.map { file(_1) }
      files.concat(signatures.map { signature_file(_1) })
      env = @project.targets.map { @service.signature_services.fetch(_1.name).latest_env }.first
      # The environment comes with the calls, but the JSON a caller saves
      # from them does not: name the libraries as scarp does, so the same
      # JSON read with --calls builds the same environment.
      targets = @project.targets.map do |target|
        paths = signatures.select { target.possible_signature_file?(_1) }
        { "signature_files" => paths.map(&:to_s), "libraries" => libraries(target) }
      end
      attachment_sites = {} #: Hash[String, Array[[Integer, Integer, Integer]]]
      if type_arguments
        sources.each do |path|
          typing = @service.source_files[path]&.typing
          attachment_sites[path.to_s] = type_argument_sites(typing.source.node) if typing
        end
      end
      Calls.new({ "version" => 1, "files" => files, "targets" => targets }, env: env, type_argument_sites: attachment_sites)
    end

    # The core and each library the target loads, with the folder its
    # signatures are read from. Hierarchy.load builds the environment from
    # them when the JSON comes without one.
    # @rbs target: untyped
    def libraries(target) #: Array[Hash[String, String]]
      found = [] #: Array[Hash[String, String]]
      target.new_env_loader.each_dir do |source, dir|
        case source
        when :core then found << { "name" => "core", "path" => dir.to_s }
        when ::RBS::EnvironmentLoader::Library then found << { "name" => source.name, "path" => dir.to_s }
        end
      end
      found
    end

    # The type of each local variable where a line and a column stand, as
    # Steep knows it there, after the flow before it narrowed it. Steep finds
    # it by checking the file again with a cursor, as its hover does.
    # @rbs path: String
    # @rbs line: Integer
    # @rbs column: Integer
    def locals_at(path, line, column) #: Hash[Symbol, untyped]?
      target = @project.target_for_source_path(Pathname(path)) or return nil
      subtyping = @service.signature_services.fetch(target.name).current_subtyping or return nil
      source = Steep::Source.parse(content(path), path: Pathname(path), factory: subtyping.factory)
      resolver = ::RBS::Resolver::ConstantResolver.new(builder: subtyping.factory.definition_builder)
      cursor = source.buffer.loc_to_pos([line, column])
      typing = Steep::Services::TypeCheckService.type_check(source: source, subtyping: subtyping, constant_resolver: resolver, cursor: cursor)
      env = typing.cursor_context.context&.type_env or return nil
      env.local_variable_types.transform_values { _1[0] }
    end

    # The type Steep gave the node that spans the characters from `first` to
    # `last` of a file it checked, or nil.
    # @rbs path: String
    # @rbs first: Integer
    # @rbs last: Integer
    def type_at(path, first, last) #: untyped
      file = @service.source_files[Pathname(path)] or return nil
      typing = file.typing or return nil
      node = find(file.node, first, last, typing) or return nil
      typing.type_of(node: node)
    end

    # Expand in this file's target, after flow typing has removed values
    # already handled by a guard. A broad Symbol has no finite list.
    # @rbs path: String
    # @rbs loc: Prism::Location
    def symbols_at(path, loc) #: Array[Symbol]?
      target = @project.target_for_source_path(Pathname(path)) or return
      subtyping = @service.signature_services.fetch(target.name).current_subtyping or return
      type = type_at(path, loc.start_character_offset, loc.end_character_offset) or return
      expanded = subtyping.factory.deep_expand_alias(type) or return
      members = expanded.is_a?(Steep::AST::Types::Union) ? expanded.types : [expanded]
      values = [] #: Array[Symbol]
      members.each do |member|
        return unless member.is_a?(Steep::AST::Types::Literal) && member.value.is_a?(Symbol)
        values << member.value
      end
      values.uniq
    end

    # A signature change can affect local reads without changing a call.
    # Keep the inferred type at each expression, including narrowed branches.
    # @rbs path: String
    # @rbs loc: Prism::Location
    def body_types(path, loc) #: Array[String]?
      file = @service.source_files[Pathname(path)] or return
      typing = file.typing or return
      first = loc.start_character_offset
      last = loc.end_character_offset
      return unless find_def(file.node, first, last)
      types = [] #: Array[String]
      typing.each_typing do |node, type|
        range = node.location.expression
        next unless range && first <= range.begin_pos && range.end_pos <= last
        types << [range.begin_pos, range.end_pos, node.type, type.to_s].to_s.gsub(/\b([A-Z][A-Za-z_]*)\(\d+\)/, '\1(_)')
      end
      types.sort unless types.empty?
    end

    # The type Steep gives what a method returns, read from its body: the last
    # expression's type with every `return`'s value, outside nested defs and
    # lambdas, as RBS text; nil when Steep did not type the def.
    # @rbs path: String
    # @rbs first: Integer
    # @rbs last: Integer
    def returns_of(path, first, last) #: String?
      file = @service.source_files[Pathname(path)] or return nil
      typing = file.typing or return nil
      node = find_def(file.node, first, last) or return nil
      body = node.type == :def ? node.children[2] : node.children[3]
      return "nil" unless body
      types = [typing.type_of(node: body)]
      stack = [body]
      while (n = stack.pop)
        next unless n.respond_to?(:children) && n.respond_to?(:type)
        next if %i[def defs].include?(n.type)
        next if n.type == :block && n.children[0].respond_to?(:type) && n.children[0].type == :lambda
        if n.type == :return
          value = n.children
          types << (value.empty? ? Steep::AST::Builtin.nil_type : typing.type_of(node: value.size == 1 ? value[0] : n))
        end
        n.children.each { stack << _1 }
      end
      Steep::AST::Types::Union.build(types: types).to_s
    rescue StandardError
      nil
    end

    # Check a single, proposed method in a fresh class reopening. The
    # method has no signature yet and the other definitions live elsewhere.
    # @rbs path: String
    # @rbs text: String
    def delegate_body(path, text) #: [Calls::Call, Calls::Call]?
      target = @project.target_for_source_path(Pathname(path)) or return
      subtyping = @service.signature_services.fetch(target.name).current_subtyping or return
      source = Steep::Source.parse(text, path: Pathname(path), factory: subtyping.factory)
      resolver = ::RBS::Resolver::ConstantResolver.new(builder: subtyping.factory.definition_builder)
      typing = Steep::Services::TypeCheckService.type_check(source: source, subtyping: subtyping, constant_resolver: resolver, cursor: nil)
      return if typing.errors.any? { !%w[Ruby::UndeclaredMethodDefinition Ruby::MethodDefinitionMissing].include?(_1.diagnostic_code) }
      calls = typing.method_calls.map { |node, call| Calls::Call.new(path, call_json(node, call, typing)) }
      return unless calls.size == 2 && calls.all? { _1.kind == "typed" }
      inner, outer = calls.sort_by { _1.data.dig("end", "column") }
      [inner, outer]
    end

    # Only the resolved signature on this send knows the keyword's type
    # after substituting the receiver's type arguments.
    # @rbs path: String
    # @rbs loc: Prism::Location
    # @rbs key: Symbol
    def keyword_at(path, loc, key) #: [String, String]?
      typing = @service.source_files[Pathname(path)]&.typing or return
      node = find(typing.source.node, loc.start_character_offset, loc.end_character_offset, typing) or return
      call = typing.method_calls[node] or return
      return unless KINDS[call.class.name.to_s] == "typed" && call.method_decls.size == 1
      decl = call.method_decls.first
      member = decl.method_def.member
      return unless member.is_a?(RBS::AST::Members::MethodDefinition) && member.overloads.size == 1 && !member.overloading?
      return unless decl.method_type.type_params.empty?
      params = call.actual_method_type.type.params or return
      type = params.required_keywords[key] || params.optional_keywords[key] or return
      return if type.to_s.match?(/\b(untyped|bot|void)\b/)
      [decl.method_name.to_s, type.to_s]
    end

    # Recheck a hypothetical edit in the service's memory, leaving the
    # workspace untouched. Other files depend on signatures, which stay put.
    # @rbs path: String
    # @rbs text: String
    def same_file_typing?(path, text) #: bool
      key = Pathname(path)
      original = File.read(File.join(@root, path), encoding: "UTF-8")
      before = file(key)
      begin
        @service.update(changes: { key => [Steep::Services::ContentChange.string(text)] })
        after = file(key)
        return false unless after["status"] == "typed"
        a = Calls.new({ "files" => [before] })
        b = Calls.new({ "files" => [after] })
        a.differences(b, []).empty?
      ensure
        @service.update(changes: { key => [Steep::Services::ContentChange.string(original)] })
      end
    end

    private

    # Cursor queries must see the same isolated edit as the type check.
    # @rbs path: String
    def content(path) #: String
      @overrides.fetch(path) { File.read(File.join(@root, path), encoding: "UTF-8") }
    end

    # @rbs node: untyped
    # @rbs first: Integer
    # @rbs last: Integer
    def find_def(node, first, last) #: untyped
      return nil unless node.respond_to?(:children) && node.respond_to?(:location)
      range = node.location.expression
      return nil if range && (range.begin_pos > first || range.end_pos < last)
      return node if range && range.begin_pos == first && range.end_pos == last && %i[def defs].include?(node.type)
      node.children.each do |child|
        hit = find_def(child, first, last)
        return hit if hit
      end
      nil
    end

    # @rbs node: untyped
    # @rbs first: Integer

    # @rbs last: Integer
    # @rbs typing: untyped
    def find(node, first, last, typing) #: untyped
      return nil unless node.respond_to?(:children) && node.respond_to?(:location)
      range = node.location.expression
      return nil if range && (range.begin_pos > first || range.end_pos < last)
      return node if range && range.begin_pos == first && range.end_pos == last && typing.has_type?(node)
      node.children.each do |child|
        hit = find(child, first, last, typing)
        return hit if hit
      end
      nil
    end

    # A Ruby typing can survive an invalid RBS edit, for example when
    # an included module loses a method required by its self type.
    # Run signature validation separately, as Steep does in its worker.
    # @rbs path: Pathname
    def signature_file(path) #: Hash[String, untyped]
      diagnostics = @project.targets.flat_map do |target|
        next [] unless target.possible_signature_file?(path)
        @service.validate_signature(path: path, target: target).map do |error|
          start = start_of_location(error.location)
          message = [error.header_line, error.detail_lines].compact.join("\n")
          { "code" => error.diagnostic_code, "start" => start, "message" => message }
        end
      end
      { "path" => path.to_s, "kind" => "signature", "diagnostics" => diagnostics.uniq }
    end

    # @rbs path: Pathname
    def file(path) #: Hash[String, untyped]
      target = @project.target_for_source_path(path) or return { "path" => path.to_s, "kind" => "ruby", "status" => "unread" }
      diagnostics = SteepJoins.exact { @service.typecheck_source(path: path, target: target) } || []
      typing = @service.source_files.fetch(path).typing
      return { "path" => path.to_s, "kind" => "ruby", "status" => "error", "diagnostics" => [] } unless typing
      calls = typing.method_calls.map { |node, call| call_json(node, call, typing) }
      calls.sort_by! { [_1.dig("start", "line"), _1.dig("start", "column")] }
      {
        "path" => path.to_s, "kind" => "ruby", "status" => "typed", "calls" => calls,
        "diagnostics" => diagnostics.map { diagnostic_json(_1) }
      }
    end

    # Steep can insert separate application nodes with the same comment.
    # Use the wrapped call, since the comment stores only one node.
    # @rbs root: untyped
    def type_argument_sites(root) #: Array[[Integer, Integer, Integer]]
      sites = [] #: Array[[Integer, Integer, Integer]]
      nodes = [root] #: Array[untyped]
      until nodes.empty?
        node = nodes.pop
        next unless node.respond_to?(:type) && node.respond_to?(:children)
        if node.type == :tapp
          call, annotation = node.children
          call = call.children.first if %i[block numblock itblock].include?(call.type)
          selector = call.location.selector
          sites << [annotation.line, selector.line, selector.column]
        end
        nodes.concat(node.children)
      end
      sites.sort
    end

    # @rbs node: untyped
    # @rbs call: untyped
    # @rbs typing: untyped
    def call_json(node, call, typing) #: Hash[String, untyped]
      kind = KINDS[call.class.name.to_s]
      out = {
        "method_name" => call.method_name.to_s, "node" => node.type.to_s, "start" => start_of(node),
        "kind" => kind, "receiver_type" => call.receiver_type.to_s, "return_type" => call.return_type.to_s
      } #: Hash[String, untyped]
      if (range = node.location.expression)
        out["end"] = { "line" => range.last_line, "column" => range.last_column }
      end
      out["method_decls"] = call.method_decls.map { _1.method_name.to_s }.uniq if kind == "typed"
      send = %i[block numblock itblock].include?(node.type) ? node.children[0] : node
      if kind == "typed" && %i[send csend].include?(send.type)
        keywords = {} #: Hash[String, String]
        splats = [] #: Array[String]
        out["arguments"] = send.children.drop(2).map do |arg|
          # The type of the keyword hash as a whole can hide **options.
          # A nonempty hash may choose a different overload from an empty
          # one, even when Steep chose the one for a call without arguments.
          if arg.type == :kwargs
            arg.children.each do |pair|
              if pair.type == :pair && pair.children[0].type == :sym
                keywords[pair.children[0].children[0].to_s] = argument_type(typing, pair.children[1])
              else
                splats << argument_type(typing, pair)
              end
            end
          end
          info = { "node" => arg.type.to_s, "type" => argument_type(typing, arg) } #: Hash[String, untyped]
          if arg.type == :hash
            entries = {} #: Hash[String, String]
            arg.children.each do |pair|
              if pair.type == :pair && pair.children[0].type == :sym
                entries[pair.children[0].children[0].to_s] = argument_type(typing, pair.children[1])
              end
            end
            info["entries"] = entries unless entries.empty?
          end
          info
        end
        out["keywords"] = keywords unless keywords.empty?
        out["keyword_splats"] = splats unless splats.empty?
      end
      out["receiver_chain"] = chain(node, call, typing) if kind == "untyped"
      out
    end

    # @rbs typing: untyped
    # @rbs node: untyped
    def argument_type(typing, node) #: String
      typing.type_of(node: node).to_s
    rescue StandardError
      "untyped"
    end

    # The receiver, its receiver, and on, while the type is untyped; the
    # last link carries the context of the call, where the type was lost.
    # @rbs node: untyped
    # @rbs call: untyped
    # @rbs typing: untyped
    def chain(node, call, typing) #: Array[Hash[String, untyped]]
      send = %i[block numblock itblock].include?(node.type) ? node.children[0] : node
      links = [] #: Array[Hash[String, untyped]]
      current = send.children[0] if %i[send csend].include?(send.type)
      while current
        type = begin
          typing.type_of(node: current).to_s
        rescue StandardError
          nil
        end
        break unless type == "untyped"
        link = { "node" => current.type.to_s, "start" => start_of(current), "type" => type } #: Hash[String, untyped]
        # Steep falls back to untyped only for an undeclared ivar read.
        # A read of an explicitly untyped ivar has no such diagnostic.
        if current.type == :ivar
          link["in_type_env"] = typing.errors.none? { _1.diagnostic_code == "Ruby::FallbackAny" && _1.node.equal?(current) }
        end
        links << link
        current = %i[send csend].include?(current.type) ? current.children[0] : nil
      end
      if (last = links.last)
        # The call's context is a method (`::Room#score`), a module, or the top level.
        where = call.context.respond_to?(:method_name) ? call.context.method_name.to_s : call.context.to_s.delete("@")
        owner, name = where.split(/[#.]/, 2)
        last["context"] = { "class_name" => owner, "method_name" => name }
      end
      links
    end

    # @rbs diagnostic: untyped
    def diagnostic_json(diagnostic) #: Hash[String, untyped]
      { "code" => diagnostic.diagnostic_code, "start" => start_of_location(diagnostic.location), "message" => diagnostic.header_line }
    end

    # @rbs node: untyped
    def start_of(node) #: Hash[String, Integer]
      start_of_location(node.location.expression)
    end

    # @rbs location: untyped
    def start_of_location(location) #: Hash[String, Integer]
      return { "line" => 0, "column" => 0 } unless location
      if location.is_a?(RBS::Location)
        return { "line" => location.start_line, "column" => location.start_column }
      end
      { "line" => location.line, "column" => location.column }
    end
  end
end
