# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # Locate type names in resolved signatures. Spelling alone cannot tell
  # Cart::item from Order::item, or a type from a parameter of that name.
  class TypeAlias
    # @rbs @source: Source
    # @rbs @env: RBS::Environment
    # @rbs @files: Hash[String, RBS::Source::RBS]
    # @rbs @name: RBS::TypeName
    # @rbs @replacement: String
    # @rbs @before: Calls

    # @rbs @expected: RBS::Types::t?
    attr_reader :candidates #: Array[[Integer, Integer]]
    attr_reader :edits #: Array[Rename::Edit]
    attr_reader :blockers #: Array[Rename::Blocker]

    # @rbs calls: Calls
    # @rbs source: Source
    # @rbs name: String
    # @rbs at: String?
    def initialize(calls, source, name:, at: nil) #: void
      @source = source
      @before = calls
      @env = Hierarchy.load(calls, source.root).env
      @candidates = []
      @edits = []
      @blockers = []
      @files = {}
      @replacement = ""
      raise ArgumentError, "expected a type alias such as Cart::totals" unless name.match?(/\A(?:::)?(?:[A-Z]\w*::)*[a-z]\w*\z/)
      @name = RBS::TypeName.parse(name).absolute!
      @env.each_rbs_source do |src|
        path = src.buffer.name.to_s
        @files[path] = src if calls.signature_paths.include?(path)
      end
      if (@before.signature_paths - @files.keys).any?
        refuse("", 0, "not all signatures belong to one environment", "check the project in one Steep target")
        return
      end
      at ? extract(at) : inline
    end

    def ok? #: bool
      blockers.empty?
    end

    def write #: Hash[String, String]
      before = {} #: Hash[String, String]
      edits.group_by(&:path).each do |path, list|
        text = @source.text(path)
        before[path] = text
        out = text.dup
        list.sort_by(&:from).reverse_each { |edit| out[edit.from...edit.to] = edit.text.b }
        File.binwrite(File.join(@source.root, path), out)
      end
      before
    rescue StandardError
      before&.each { |path, text| File.binwrite(File.join(@source.root, path), text) }
      raise
    end

    # The only runtime source edits are in comments. Even the positions
    # of the calls should agree.
    # @rbs after: Calls
    def differences(after) #: Array[[String, Integer, Integer]]
      a = keys(@before)
      b = keys(after)
      changes = (a.keys | b.keys).filter_map { |k| [k, a[k].to_i, b[k].to_i] unless a[k] == b[k] } #: Array[[String, Integer, Integer]]
      env = after.env
      if @expected
        changes << ["definition of #{@name}", 1, 0] unless env && env.type_alias_decls[@name]&.decl&.type == @expected
      else
        changes << ["removed #{@name}", 1, 0] unless env && !env.type_alias_decls.key?(@name)
      end
      changes
    end

    private

    # A call can now report the alias instead of its definition. Expand
    # just that name in the type tree, leaving unrelated aliases alone.
    # @rbs text: String?
    def normalized(text) #: String?
      return unless text
      type = RBS::Parser.parse_type(text, require_eof: true)
      type ? expand(type).to_s : text
    rescue RBS::ParsingError
      text
    end

    # @rbs type: RBS::Types::t
    def expand(type) #: RBS::Types::t
      if type.is_a?(RBS::Types::Alias) && type.name == @name && type.args.empty?
        @expected || @env.type_alias_decls.fetch(@name).decl.type
      else
        type.map_type { expand(_1) }
      end
    end

    # @rbs calls: Calls
    def keys(calls) #: Hash[String, Integer]
      list = calls.each_call.map { |c| [c.path, c.line, c.column, c.name, c.kind, normalized(c.receiver_type), normalized(c.data["return_type"]), c.decls.sort].to_s }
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

    # Use a location in the resolved tree, so an Item in the replacement
    # keeps its namespace even if the new declaration changes the nesting.
    # @rbs at: String
    def extract(at) #: void
      match = at.match(/\A(.+):(\d+):(\d+)\z/) or raise ArgumentError, "expected FILE:LINE:COLUMN"
      path = match[1].to_s
      line = match[2].to_i
      column = match[3].to_i
      src = @files[path]
      unless src && line > 0 && column > 0 && column <= src.buffer.content.lines[line - 1].to_s.chomp.size
        return refuse(path, line, "the position is outside the checked signatures", "select the first character of a type, counting from 1")
      end
      return refuse(path, line, "a generator owns this file", "edit its original type comments instead") if generated?(path)
      locator = RBS::Locator.new(buffer: src.buffer, dirs: src.directives, decls: src.declarations)
      parts = locator.find(line: line, column: column - 1)
      owner = nil #: (RBS::AST::Declarations::Class | RBS::AST::Declarations::Module)?
      type = nil #: RBS::Types::t?
      parts.each do |part|
        case part
        when RBS::AST::Declarations::Class, RBS::AST::Declarations::Module
          owner ||= part
        when RBS::Types::ClassInstance, RBS::Types::Tuple, RBS::Types::Record, RBS::Types::Union, RBS::Types::Optional
          type = part if part.location&.start_loc == [line, column - 1]
        end
      end
      unless owner && type && (loc = type.location) && parts.any? { _1.is_a?(RBS::AST::Members::MethodDefinition) }
        return refuse(path, line, "no closed type starts here", "select the start of a class, tuple, record or union type in a method signature")
      end
      unless @name.namespace.path.empty? && !@env.type_alias_decls.keys.any? { _1.name == @name.name } &&
          @files.values.none? { _1.buffer.content.match?(/\b#{Regexp.escape(@name.name.to_s)}\b/) }
        return refuse(path, line, "#{@name.name} may shadow an existing name", "choose a new, unqualified lowercase name")
      end
      return unless closed?(type, [])
      owner_name = owner.name.to_s
      @name = RBS::TypeName.parse("#{owner_name}::#{@name.name}")
      @expected = type
      place = owner.location
      unless place && place.start_line < line && place.source.lines.first.to_s.match?(/\A(?:class|module)\s+[:\w]+\s*$/)
        return refuse(path, line, "the header is not a plain class or module", "choose a simple class or module declaration")
      end
      content = src.buffer.content
      first = content.lines.take(place.start_line).join
      indent = first.lines.last.to_s[/\A[ \t]*/].to_s + "  "
      newline = first.end_with?("\r\n") ? "\r\n" : "\n"
      declaration = "#{indent}type #{@name.name} = #{type}#{newline}"
      begin
        RBS::Parser.parse_signature(declaration)
      rescue RBS::ParsingError
        return refuse(path, line, "#{@name.name} cannot name this type", "choose a lowercase alias that is not a keyword")
      end
      if loc.start_line != loc.end_line || src.directives.any?
        return refuse(path, line, "the type spans lines or the file contains directives", "choose a one-line type in a signature without imports")
      end
      @replacement = @name.name.to_s
      replace(path, loc, 0, "signature")
      edits << Rename::Edit.new(path: path, from: first.bytesize, to: first.bytesize, text: declaration, why: "definition")
      owner.members.each do |member|
        next unless member.is_a?(RBS::AST::Members::MethodDefinition)
        member.overloads.each { |o| o.method_type.each_type { |part| similar(part, type) } }
      end
    end

    # @rbs part: untyped
    # @rbs selected: untyped
    def similar(part, selected) #: void
      loc = part.location
      if loc && part == selected && loc.start_pos != selected.location.start_pos
        @candidates << [loc.start_line, loc.start_column + 1]
      end
      part.each_type { |child| similar(child, selected) }
    end

    def inline #: void
      decl = @env.type_alias_decls[@name]&.decl
      loc = decl&.location
      unless decl && loc && @files.key?(loc.buffer.name.to_s)
        return refuse("", 0, "#{@name} is not a project type alias", "choose a type declared in a checked signature")
      end
      path = loc.buffer.name.to_s
      if @source.project_files.any? { _1.end_with?(".gemspec") } && path.start_with?("sig/")
        return refuse(path, loc.start_line, "a gem may publish #{@name}", "keep aliases in public signatures")
      end
      text = @source.text(path)
      line = text.lines[loc.start_line - 1].to_s
      unless decl.type_params.empty? && line.strip == loc.source.b && !generated?(path) && decl.comment.nil? && decl.annotations.empty?
        return refuse(path, loc.start_line, "the alias is generated, documented, generic or shares a line", "choose a standalone, handwritten type without parameters or attached comments")
      end
      return unless closed?(decl.type, [@name])
      @replacement = "(#{decl.type})"
      return refuse(path, loc.start_line, "the declaration has no resolvable type", "fix the type in its original scope") unless RBS::Parser.parse_type(@replacement, require_eof: true) == decl.type
      @files.each { |file, src| references(file, src) }
      @source.ruby_paths.each { comments(_1) }
      (@source.project_files.grep(/\.rbs\z/) - @files.keys).each do |file|
        next unless File.file?(File.join(@source.root, file)) && @source.text(file).match?(/\b#{Regexp.escape(@name.name.to_s)}\b/)
        refuse(file, 0, "a signature outside the checker may name #{@name}", "add the file to the Steep target")
      end
      return unless ok?
      return refuse(path, loc.start_line, "#{@name} has no uses", "choose an alias with references") if edits.empty?
      start = text.lines.take(loc.start_line - 1).sum(&:bytesize)
      edits << Rename::Edit.new(path: path, from: start, to: start + line.bytesize, text: "", why: "definition")
    end

    # Follow through containers too: Array[tree] can refer back to tree.
    # @rbs type: untyped
    # @rbs chain: Array[RBS::TypeName]
    def closed?(type, chain) #: bool
      if type.is_a?(RBS::Types::Alias)
        if chain.include?(type.name)
          return !!refuse("", 0, "recursive type #{(chain + [type.name]).join(' -> ')}", "keep the recursive alias")
        end
        decl = @env.type_alias_decls[type.name]&.decl
        return !!refuse("", 0, "cannot expand #{type}", "use a resolved type without parameters") unless decl && type.args.empty?
        return closed?(decl.type, chain + [type.name])
      end
      if type.is_a?(RBS::Types::Bases::Self) || type.is_a?(RBS::Types::Bases::Instance) || type.is_a?(RBS::Types::Bases::Class) ||
          type.is_a?(RBS::Types::Variable) || (type.respond_to?(:name) && type.name.is_a?(RBS::TypeName) && !type.name.absolute?)
        return !!refuse("", 0, "the type #{type} depends on its scope", "qualify its names and bind its type variables")
      end
      type.each_type { |child| return false unless closed?(child, chain) }
      true
    end

    # @rbs path: String
    def generated?(path) #: bool
      path.start_with?("sig/generated/") || @source.text(path).start_with?("# Generated")
    end

    # @rbs path: String
    # @rbs src: RBS::Source::RBS
    def references(path, src) #: void
      return unless src.buffer.content.include?(@name.name.to_s)
      if src.directives.any?
        return refuse(path, 1, "a use directive can rename #{@name}", "spell the imported types out first")
      end
      locator = RBS::Locator.new(buffer: src.buffer, dirs: src.directives, decls: src.declarations)
      RBS::Parser.lex(src.buffer).value.each do |token|
        next unless token.value == @name.name.to_s
        pos = token.location
        components = locator.find(line: pos.start_line, column: pos.start_column)
        type = components.find { _1.is_a?(RBS::Types::Alias) }
        unless type.is_a?(RBS::Types::Alias) && type.name == @name && type.location
          if components.any? { _1.is_a?(RBS::AST::Members::Include) || _1.is_a?(RBS::AST::Members::Extend) || _1.is_a?(RBS::AST::Members::Prepend) || _1.is_a?(RBS::AST::Declarations::Class::Super) || _1.is_a?(RBS::AST::Declarations::Module::Self) }
            refuse(path, pos.start_line, "a superclass or mixin might use #{@name}", "expand that reference first")
          end
          next
        end
        next unless type.location[:name]&.end_pos == pos.end_pos
        unless type.args.empty?
          refuse(path, pos.start_line, "the reference has type arguments", "correct its arity first")
          next
        end
        if generated?(path)
          refuse(path, pos.start_line, "the use is generated", "expand it in the generator input and regenerate the signature")
        else
          replace(path, type.location, 0, "signature")
        end
      end
    end

    # @rbs path: String
    # @rbs loc: RBS::Location
    # @rbs base: Integer
    # @rbs why: String
    def replace(path, loc, base, why) #: void
      from = base + loc.buffer.content[0, loc.start_pos].to_s.bytesize
      edits << Rename::Edit.new(path: path, from: from, to: from + loc.source.bytesize, text: @replacement, why: why)
    end

    # Parse the type part only. A keyword label or a parameter can
    # have exactly the same name as an alias.
    # @rbs path: String
    def comments(path) #: void
      @source.tree(path).comments.each do |comment|
        loc = comment.location
        text = loc.slice
        next unless text.match?(/\A#\s*(?::|@rbs|@type|\[)/) && text.match?(/\b#{Regexp.escape(@name.name.to_s)}\b/)
        match = text.match(/\A#(?:\s*:|\s*@rbs\s+@?\w+:|\s*@type\s+var\s+\w+:)\s*(.+)\z/)
        unless match && @before.ruby_paths.include?(path)
          refuse(path, loc.start_line, "cannot resolve the type comment", "use a checked, single-line type annotation")
          next
        end
        code = match[1].to_s
        base = loc.end_offset - code.bytesize
        begin
          type = code.include?("->") ? RBS::Parser.parse_method_type(code, require_eof: true) : RBS::Parser.parse_type(code, require_eof: true)
          comment_type(path, type, base) if type
        rescue RBS::ParsingError
          refuse(path, loc.start_line, "cannot parse the type comment", "write the type on one line")
        end
      end
    end

    # @rbs path: String
    # @rbs type: untyped
    # @rbs base: Integer
    def comment_type(path, type, base) #: void
      if type.is_a?(RBS::Types::Alias) && type.name.name == @name.name && type.location
        context = nil #: RBS::Resolver::context
        node = @source.tree(path).value #: Prism::Node?
        while node
          node = node.compact_child_nodes.find { _1.location.start_offset <= base && base < _1.location.end_offset }
          if node.is_a?(Prism::ClassNode) || node.is_a?(Prism::ModuleNode)
            outer = context ? context[1].to_s : ""
            owner = node.constant_path.slice
            context = [context, RBS::TypeName.parse(owner.start_with?("::") ? owner : "#{outer}::#{owner}")]
          end
        end
        resolved = RBS::Resolver::TypeNameResolver.build(@env).resolve(type.name, context: context)
        unless resolved && type.args.empty?
          return refuse(path, @source.text(path).byteslice(0, base).to_s.count("\n") + 1, "the alias #{type.name} is unresolved", "use the absolute RBS name")
        end
        replace(path, type.location, base, "comment") if resolved == @name
      end
      type.each_type { |child| comment_type(path, child, base) }
    end
  end
end
