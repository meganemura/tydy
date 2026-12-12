# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # Locate type names in resolved signatures. Spelling alone cannot tell
  # Cart::item from Order::item, or a type from a parameter of that name.
  class TypeAlias
    # @rbs @source: Source
    # @rbs @env: RBS::Environment
    # @rbs @resolver: RBS::Resolver::TypeNameResolver
    # @rbs @files: Hash[String, RBS::Source::RBS]
    # @rbs @name: RBS::TypeName
    # @rbs @replacement: String
    # @rbs @before: Calls
    # @rbs @renamed: RBS::TypeName?
    # @rbs @bindings: Hash[String, Array[RBS::TypeName]]
    # @rbs @expected: RBS::Types::t?

    attr_reader :candidates #: Array[[Integer, Integer]]
    attr_reader :edits #: Array[Rename::Edit]
    attr_reader :blockers #: Array[Rename::Blocker]

    # @rbs calls: Calls
    # @rbs source: Source
    # @rbs name: String
    # @rbs at: String?
    # @rbs to: String?
    def initialize(calls, source, name:, at: nil, to: nil) #: void
      @source = source
      @before = calls
      @env = Hierarchy.load(calls, source.root).env
      @resolver = RBS::Resolver::TypeNameResolver.build(@env)
      @candidates = []
      @edits = []
      @blockers = []
      @files = {}
      @bindings = {}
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
      if to
        rename(to)
      elsif at
        extract(at)
      else
        inline
      end
    end

    def ok? #: bool
      blockers.empty?
    end

    def write #: Hash[String, String]
      before = {} #: Hash[String, String]
      edits.group_by(&:path).each do |path, list|
        text = @source.text(path)
        before[path] = text
        File.binwrite(File.join(@source.root, path), edited(text, list))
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
      if (dest = @renamed)
        unless env && after.targets.one? && after.signature_paths.sort == @files.keys.sort && preserved?(env, dest)
          changes << ["definition or references of #{dest}", 1, 0]
        end
      elsif @expected
        changes << ["definition of #{@name}", 1, 0] unless env && env.type_alias_decls[@name]&.decl&.type == @expected
      else
        changes << ["removed #{@name}", 1, 0] unless env && !env.type_alias_decls.key?(@name)
        @before.type_argument_sites.each do |path, before|
          observed = after.type_argument_sites[path]
          changes << ["explicit type argument sites in #{path}", before.size, observed&.size.to_i] unless before == observed
        end
      end
      changes
    end

    private

    # @rbs text: String
    # @rbs list: Array[Rename::Edit]
    def edited(text, list) #: String
      out = text.b
      list.sort_by(&:from).reverse_each { |edit| out[edit.from...edit.to] = edit.text.b }
      out
    end

    # Only an alias node can change. A record key, string or symbol with
    # the same spelling in a call's type must compare exactly.
    # @rbs text: String?
    # @rbs before: bool
    def normalized(text, before) #: String?
      return unless text
      type = RBS::Parser.parse_type(text, require_eof: true)
      return text unless type
      if (dest = @renamed)
        return type.to_s unless before
        return type.map_type_name { |name, _, node| node.is_a?(RBS::Types::Alias) && name == @name ? dest : name }.to_s
      end
      expand(type).to_s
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
      before = calls.equal?(@before)
      list = calls.each_call.map do |c|
        [c.path, c.line, c.column, c.name, c.kind, normalized(c.receiver_type, before), normalized(c.data["return_type"], before), c.decls.sort].to_s
      end
      list += calls.diagnostics.map { |path, d| [path, d].to_s }
      list += calls.untyped_paths
      return list.tally if @renamed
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
      return unless closed?(type, [])
      unless extract_name_available?
        return refuse(path, line, "#{@name.name} may shadow an existing name", "choose a new, unqualified lowercase name")
      end
      if src.directives.any? { !_1.is_a?(RBS::AST::Directives::Use) }
        return refuse(path, line, "the signature has an unsupported directive", "choose a signature with normal name resolution")
      end
      if contains_rbs_comment?(loc.source)
        return refuse(path, line, "the selected type contains a comment", "move the comment before extracting the type")
      end
      header = extract_header(src.buffer.content, owner, line)
      unless header
        return refuse(path, line, "the class or module header has no separate insertion line", "choose a non-generic declaration with its header on separate lines")
      end
      first, indent, newline = header
      @name = RBS::TypeName.new(namespace: owner.name.to_namespace, name: @name.name)
      @expected = type
      declaration = "#{indent}type #{@name.name} = #{type}#{newline}"
      begin
        RBS::Parser.parse_signature(declaration)
      rescue RBS::ParsingError
        return refuse(path, line, "#{@name.name} cannot name this type", "choose a lowercase alias that is not a keyword")
      end
      @replacement = src.directives.empty? ? @name.name.to_s : @name.to_s
      replace(path, loc, 0, "signature")
      edits << Rename::Edit.new(path: path, from: first.bytesize, to: first.bytesize, text: declaration, why: "definition")
      unless extract_resolves?(path, line + 1, column - 1, type)
        return refuse(path, line, "the extracted reference does not resolve to the new alias", "choose a fresh name and check the signature")
      end
      owner.members.each do |member|
        next unless member.is_a?(RBS::AST::Members::MethodDefinition)
        member.overloads.each { |o| o.method_type.each_type { |part| similar(part, type) } }
      end
    end

    # A new name can be exposed by a wildcard import. Check signatures and
    # type comments for the name, even when the checker has no binding for it.
    def extract_name_available? #: bool
      return false unless @name.namespace.path.empty?
      return false if @env.type_alias_decls.keys.any? { _1.name == @name.name }
      spelling = /\b#{Regexp.escape(@name.name.to_s)}\b/
      return false if @env.each_rbs_source.any? { signature_uses_name?(_1, spelling) }
      ruby_paths = @source.ruby_paths.to_set
      (@source.project_files | @source.ruby_paths).none? do |path|
        next false if @files.key?(path) || !File.file?(File.join(@source.root, path))
        if path.end_with?(".rbs")
          @source.text(path).match?(spelling)
        elsif ruby_paths.include?(path)
          @source.text(path).match?(spelling) &&
            @source.comment_groups(path).any? { |_, text| text.match?(/\A#\s*(?::|@rbs|@type|\[|\||\$)/) && text.match?(spelling) }
        else
          false
        end
      end
    end

    # @rbs src: RBS::Source::RBS
    # @rbs spelling: Regexp
    def signature_uses_name?(src, spelling) #: bool
      return false unless src.buffer.content.match?(spelling)
      return true if @files.key?(src.buffer.name.to_s)
      return true if aliases(src).any? { _1.location&.[](:name)&.source.to_s.split("::").last == @name.name.to_s }
      src.directives.any? do |directive|
        directive.is_a?(RBS::AST::Directives::Use) && directive.clauses.any? do |clause|
          clause.is_a?(RBS::AST::Directives::Use::SingleClause) &&
            (clause.type_name.name == @name.name || clause.new_name == @name.name)
        end
      end
    end

    # A superclass can continue the header after the class name. Insert
    # after the last header line, before any documentation for a member.
    # @rbs content: String
    # @rbs owner: RBS::AST::Declarations::Class | RBS::AST::Declarations::Module
    # @rbs line: Integer
    def extract_header(content, owner, line) #: [String, String, String]?
      place = owner.location
      return unless place && owner.type_params.empty?
      return if owner.is_a?(RBS::AST::Declarations::Module) && !owner.self_types.empty?
      superclass = owner.super_class if owner.is_a?(RBS::AST::Declarations::Class)
      last = superclass&.location || place[:name]
      return unless last && last.end_line < line
      lines = content.lines
      prefix = lines[place.start_line - 1].to_s[0...place.start_column].to_s
      return unless prefix.match?(/\A[ \t]*\z/)
      tail = lines[last.end_line - 1].to_s[last.end_column..].to_s
      return unless tail.match?(/\A[ \t]*\r?\n\z/)
      first = lines.take(last.end_line).join
      [first, prefix + "  ", tail.end_with?("\r\n") ? "\r\n" : "\n"]
    end

    # @rbs path: String
    # @rbs line: Integer
    # @rbs column: Integer
    # @rbs expected: RBS::Types::t
    def extract_resolves?(path, line, column, expected) #: bool
      env = preview
      return false unless env.type_alias_decls[@name]&.decl&.type == expected
      src = env.each_rbs_source.find { _1.buffer.name.to_s == path }
      return false unless src
      aliases(src).any? { |type| type.name == @name && type.location&.start_loc == [line, column] }
    rescue RBS::BaseError
      false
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

    # Re-resolve the prospective files, including those without edits. A new
    # declaration can silently capture a use of an alias in an outer scope.
    # @rbs to: String
    def rename(to) #: void
      unless @before.targets.one?
        return refuse("Steepfile", 0, "alias resolution needs one Steep target", "check all signatures in one target")
      end
      decl = @env.type_alias_decls[@name]&.decl
      loc = decl&.location
      unless decl && loc && @files.key?(loc.buffer.name.to_s)
        return refuse("", 0, "#{@name} is not a project type alias", "choose an alias in a checked signature")
      end
      path = loc.buffer.name.to_s
      unless to.match?(/\A[a-z]\w*\z/) && RBS::Parser.parse_type(to, require_eof: true).is_a?(RBS::Types::Alias)
        return refuse(path, loc.start_line, "#{to} is not an alias name", "use an unqualified lowercase name")
      end
      dest = RBS::TypeName.new(namespace: @name.namespace, name: to.to_sym)
      if @env.type_alias_decls.key?(dest)
        return refuse(path, loc.start_line, "#{dest} is already declared", "choose a free name in this namespace")
      end
      unless decl.type_params.empty?
        return refuse(path, loc.start_line, "the alias is generic", "keep aliases with type parameters")
      end
      return unless closed?(decl.type, [@name])
      @renamed = dest
      @replacement = to
      names = /\b(?:#{Regexp.escape(@name.name.to_s)}|#{Regexp.escape(to)})\b/
      external = outside_signatures(names, dest)
      return unless ok?
      rename_at(path, loc[:name], "definition")
      @files.each do |file, src|
        imported = Set[] #: Set[String]
        next unless rename_directives_safe?(file, src, names, dest, imported)
        @bindings[file] = aliases(src).map do |type|
          if type.name == @name
            if type.args.empty?
              reference = type.location&.[](:name)
              rename_at(file, reference, "signature") unless reference && imported.include?(reference.source)
            else
              refuse(file, type.location&.start_line || 0, "the alias takes no arguments", "correct the reference first")
            end
            dest
          else
            type.name
          end
        end
      end
      return unless ok?
      if @source.project_files.any? { _1.end_with?(".gemspec") } && edits.any? { _1.path.start_with?("sig/") }
        return refuse(path, loc.start_line, "a gem may publish #{@name}", "keep aliases used by public signatures")
      end
      unless preserved?(preview(@files.merge(external)), dest)
        refuse(path, loc.start_line, "#{dest} would change which alias a reference reaches", "qualify shadowed references or choose a fresh name")
      end
    rescue RBS::BaseError
      refuse("", 0, "cannot resolve the renamed signatures", "choose a fresh lowercase alias and check the RBS")
    end

    # Check the directives separately from the resolved type references.
    # Shadowed imports still carry their original targets.
    # @rbs path: String
    # @rbs src: RBS::Source::RBS
    # @rbs names: Regexp
    # @rbs dest: RBS::TypeName
    # @rbs imported: Set[String]?
    def rename_directives_safe?(path, src, names, dest, imported = nil) #: bool
      return true unless src.buffer.content.match?(names)
      src.directives.each do |directive|
        case directive
        when RBS::AST::Directives::ResolveTypeNames
          unless directive.value
            return !!refuse(path, 1, "type name resolution is disabled", "enable name resolution before renaming the alias")
          end
        when RBS::AST::Directives::Use
          if imported
            return false unless rename_import(path, directive, imported)
          else
            return false unless survives?(path, directive, 1)
          end
          directive.clauses.each do |clause|
            next unless clause.is_a?(RBS::AST::Directives::Use::SingleClause) && clause.type_name.name == dest.name
            if TypeImports.target(clause.type_name, @resolver) == dest
              return !!refuse(path, clause.location&.start_line || 1, "an import would start referring to #{dest}", "remove or change that import first")
            end
          end
        end
      end
      true
    end

    # Keep the local key even when the source spelled it implicitly. The
    # preview checks whether a later import changes any binding that uses it.
    # @rbs path: String
    # @rbs directive: RBS::AST::Directives::Use
    # @rbs imported: Set[String]
    def rename_import(path, directive, imported) #: bool
      directive.clauses.each do |clause|
        next unless clause.is_a?(RBS::AST::Directives::Use::SingleClause)
        next unless TypeImports.target(clause.type_name, @resolver) == @name
        loc = clause.location&.[](:type_name)
        unless loc && loc.start_line == loc.end_line
          return !!refuse(path, clause.location&.start_line || 1, "cannot locate the alias in the import", "place its name on one line")
        end
        key = (clause.new_name || clause.type_name.name).to_s
        replacement = clause.new_name ? @replacement : "#{@replacement} as #{key}"
        rename_at(path, loc, "signature", replacement)
        imported.add(key)
      end
      true
    end

    # @rbs names: Regexp
    # @rbs dest: RBS::TypeName
    def outside_signatures(names, dest) #: Hash[String, RBS::Source::RBS]
      external = {} #: Hash[String, RBS::Source::RBS]
      @env.each_rbs_source do |src|
        path = src.buffer.name.to_s
        next if @files.key?(path) || !src.buffer.content.match?(names)
        refs = aliases(src)
        if refs.any? { _1.name == @name }
          refuse(path, 0, "a library uses #{@name}", "keep aliases used outside the project")
        elsif rename_directives_safe?(path, src, names, dest)
          # Preview an external source from its original spelling, too.
          # Reusing its resolved tree would hide capture by a new name.
          @bindings[path] = refs.map(&:name)
          external[path] = src
        end
      end
      (@source.project_files.grep(/\.rbs\z/) - @files.keys).each do |file|
        next unless File.file?(File.join(@source.root, file)) && @source.text(file).match?(names)
        refuse(file, 0, "an unchecked signature may refer to either name", "add the signature to the Steep target")
      end
      @source.ruby_paths.each do |file|
        next unless @source.text(file).match?(names)
        continuation = 0
        @source.tree(file).comments.each do |comment|
          loc = comment.location
          next unless loc.start_line == continuation || loc.slice.match?(/\A#\s*(?::|@rbs|@type|\[|\||\$)/)
          continuation = loc.end_line + 1
          next unless loc.slice.match?(names)
          refuse(file, loc.start_line, "a type comment may refer to either name", "move its type to a checked handwritten signature")
        end
      end
      external
    end

    # Leave a relative or absolute namespace exactly as written.
    # @rbs path: String
    # @rbs loc: RBS::Location?
    # @rbs why: String
    # @rbs replacement: String
    def rename_at(path, loc, why, replacement = @replacement) #: void
      unless loc && loc.source.split("::").last == @name.name.to_s
        return refuse(path, loc&.start_line || 0, "cannot locate the alias name", "spell the alias out in the signature")
      end
      if generated?(path)
        return refuse(path, loc.start_line, "the alias occurs in a generated file", "rename it in the generator input and regenerate the signature")
      end
      last = loc.buffer.content[0, loc.end_pos].to_s.bytesize
      edits << Rename::Edit.new(path: path, from: last - @name.name.to_s.bytesize, to: last, text: replacement, why: why)
    end

    # @rbs sources: Hash[String, RBS::Source::RBS]
    def preview(sources = @files) #: RBS::Environment
      env = @env.unload(sources.values.map { _1.buffer.name }.to_set)
      by_path = edits.group_by(&:path)
      sources.each do |path, src|
        content = edited(src.buffer.content, by_path.fetch(path, [])).force_encoding(Encoding::UTF_8)
        buffer = RBS::Buffer.new(name: src.buffer.name, content: content)
        _, dirs, decls = RBS::Parser.parse_signature(buffer)
        env.add_source(RBS::Source::RBS.new(buffer, dirs, decls))
      end
      env.resolve_type_names
    end

    # @rbs env: RBS::Environment
    # @rbs dest: RBS::TypeName
    def preserved?(env, dest) #: bool
      return false if env.type_alias_decls.key?(@name)
      return false unless env.type_alias_decls[dest]&.decl&.type == @env.type_alias_decls.fetch(@name).decl.type
      found = {} #: Hash[String, Array[RBS::TypeName]]
      env.each_rbs_source do |src|
        path = src.buffer.name.to_s
        found[path] = aliases(src).map(&:name) if @bindings.key?(path)
      end
      found == @bindings
    end

    # Compare in traversal order. Columns move when a name changes length
    # and the same line can mention two different aliases with the same tail.
    # @rbs src: RBS::Source::RBS
    def aliases(src) #: Array[RBS::Types::Alias]
      result = [] #: Array[RBS::Types::Alias]
      src.declarations.each { collect_aliases(_1, result) }
      result
    end

    # @rbs node: untyped
    # @rbs result: Array[RBS::Types::Alias]
    def collect_aliases(node, result) #: void
      if node.respond_to?(:type_params)
        node.type_params.each do |param|
          [param.upper_bound_type, param.lower_bound_type, param.default_type].compact.each { collect_aliases(_1, result) }
        end
      end
      case node
      when RBS::AST::Declarations::Class, RBS::AST::Declarations::Module, RBS::AST::Declarations::Interface
        node.super_class&.args&.each { collect_aliases(_1, result) } if node.is_a?(RBS::AST::Declarations::Class)
        if node.is_a?(RBS::AST::Declarations::Module)
          node.self_types.each do |t|
            t.args.each { collect_aliases(_1, result) } if t.is_a?(RBS::AST::Declarations::Module::Self)
          end
        end
        node.members.each { collect_aliases(_1, result) }
      when RBS::AST::Members::MethodDefinition
        node.overloads.each { collect_aliases(_1.method_type, result) }
      when RBS::AST::Members::Include, RBS::AST::Members::Extend, RBS::AST::Members::Prepend
        node.args.each { collect_aliases(_1, result) }
      else
        result << node if node.is_a?(RBS::Types::Alias)
        if node.respond_to?(:each_type)
          node.each_type { collect_aliases(_1, result) }
        elsif node.respond_to?(:type)
          collect_aliases(node.type, result)
        end
      end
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
      lines = text.lines
      span = lines[(loc.start_line - 1)...loc.end_line].to_a.join
      unless decl.type_params.empty? && span.strip == loc.source.b && !generated?(path) && decl.comment.nil? && decl.annotations.empty?
        return refuse(path, loc.start_line, "the alias is generated, documented, generic or shares a line", "choose a standalone, handwritten type without parameters or attached comments")
      end
      # RBS attaches leading documentation to the declaration. Comments
      # between union members are separate tokens inside its source range.
      if contains_rbs_comment?(loc.source)
        return refuse(path, loc.start_line, "the alias contains a comment", "move the comment before expanding the alias")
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
      start = lines.take(loc.start_line - 1).sum(&:bytesize)
      edits << Rename::Edit.new(path: path, from: start, to: start + span.bytesize, text: "", why: "definition")
    end

    # RBS location ranges include interleaved comments. A string literal
    # containing a hash is a type and remains part of the replacement.
    # @rbs text: String
    def contains_rbs_comment?(text) #: bool
      RBS::Parser.lex(text).value.any? { _1.type == :tCOMMENT || _1.type == :tLINECOMMENT }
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
      # References below already carry the targets selected by RBS.
      # Directives are separate from that tree, including shadowed uses.
      src.directives.each do |directive|
        case directive
        when RBS::AST::Directives::Use
          return unless survives?(path, directive, 1)
        when RBS::AST::Directives::ResolveTypeNames
          unless directive.value
            return refuse(path, 1, "type name resolution is disabled", "enable name resolution before expanding the alias")
          end
        end
      end
      locator = RBS::Locator.new(buffer: src.buffer, dirs: src.directives, decls: src.declarations)
      # Locator does not descend into the type parameters of a type
      # alias. Take references from the resolved AST and use the
      # locator only to keep the existing restrictions on ancestors.
      aliases(src).sort_by { _1.location&.start_pos || 0 }.each do |type|
        next unless type.name == @name
        pos = type.location or return refuse(path, 0, "the alias has no source range", "use a handwritten type")
        components = locator.find(line: pos.start_line, column: pos.start_column)
        if components.any? { _1.is_a?(RBS::AST::Members::Include) || _1.is_a?(RBS::AST::Members::Extend) || _1.is_a?(RBS::AST::Members::Prepend) || _1.is_a?(RBS::AST::Declarations::Class::Super) || _1.is_a?(RBS::AST::Declarations::Module::Self) }
          refuse(path, pos.start_line, "a superclass or mixin might use #{@name}", "expand that reference first")
        elsif !type.args.empty?
          refuse(path, pos.start_line, "the reference has type arguments", "correct its arity first")
        elsif generated?(path)
          refuse(path, pos.start_line, "the use is generated", "expand it in the generator input and regenerate the signature")
        else
          replace(path, pos, 0, "signature")
        end
      end
    end

    # @rbs path: String
    # @rbs loc: RBS::Location
    # @rbs base: Integer
    # @rbs why: String
    # @rbs bare: bool
    def replace(path, loc, base, why, bare = false) #: void
      from = base + loc.buffer.content[0, loc.start_pos].to_s.bytesize
      value = bare ? @replacement.delete_prefix("(").delete_suffix(")") : @replacement
      edits << Rename::Edit.new(path: path, from: from, to: from + loc.source.bytesize, text: value, why: why)
    end

    # A removed alias must not remain in a direct import, even if a
    # later clause overrides that name. Wildcards can stay in place.
    # @rbs path: String
    # @rbs directive: RBS::AST::Directives::Use
    # @rbs first: Integer
    def survives?(path, directive, first) #: bool
      directive.clauses.each do |clause|
        next unless clause.is_a?(RBS::AST::Directives::Use::SingleClause)
        if TypeImports.target(clause.type_name, @resolver) == @name
          line = first + (clause.location&.start_line || 1) - 1
          return !!refuse(path, line, "the use directive names #{@name}", "remove or change that import first")
        end
      end
      true
    end

    # @rbs path: String
    # @rbs groups: Array[[Prism::Location, String]]
    def inline_imports(path, groups) #: RBS::Environment::UseMap?
      uses = [] #: Array[RBS::AST::Directives::Use]
      groups.each do |loc, body|
        source = TypeImports.inline_source(body)
        begin
          directive = TypeImports.parse_inline(source) if source
        rescue RBS::ParsingError
          directive = nil
        end
        unless directive
          return refuse(path, loc.start_line, "cannot read the inline use directive", "put one valid use directive in each annotation")
        end
        return unless survives?(path, directive, loc.start_line)
        uses << directive
      end
      TypeImports.map(uses, TypeImports.table(@env).compute_children)
    end

    # Parse the type part only. A keyword label or a parameter can
    # have exactly the same name as an alias.
    # @rbs path: String
    def comments(path) #: void
      groups = @source.comment_groups(path)
      return unless groups.any? { _1.last.match?(/\b#{Regexp.escape(@name.name.to_s)}\b/) }
      uses, comments = groups.partition { TypeImports.inline_source(_1.last) }
      imports = inline_imports(path, uses) unless uses.empty?
      return if !uses.empty? && !imports
      enabled = comments.any? { _1.last.chomp == "# rbs_inline: enabled" }
      observed = @before.type_argument_sites[path]&.group_by(&:first)
      first_crlf = @source.text(path).index("\r\n")
      selectors = nil #: Hash[Integer, Array[Integer]]?
      comments.each do |loc, text|
        next unless text.match?(/\b#{Regexp.escape(@name.name.to_s)}\b/)
        if (args = TypeArguments.payload(text))
          # Steep computes comment offsets after removing CR from a
          # newline, then applies them to the original RBS buffer.
          if first_crlf && first_crlf < loc.start_offset
            candidates = selectors ||= TypeArguments.selectors(@source, path)
            if candidates.key?(loc.start_line) || observed&.key?(loc.start_line)
              refuse(path, loc.start_line, "cannot verify explicit type arguments after a CRLF line ending", "keep the alias or convert the source file to LF")
            end
            next
          end
          offsets = if observed
            observed[loc.start_line]&.map { |_, line, column| @source.offset(path, line, column) }
          else
            index = selectors ||= TypeArguments.selectors(@source, path)
            index[loc.start_line]
          end
          application(path, loc, args, offsets) if offsets
          next
        end
        next unless text.match?(/\A#\s*(?::|@rbs|@type|\[)/)
        match = text.match(/\A#(?:\s*:|\s*@rbs\s+@?\w+:|\s*@type\s+var\s+\w+:)\s*(.+)\z/m)
        unless match && @before.ruby_paths.include?(path)
          refuse(path, loc.start_line, "cannot resolve the type comment", "use a checked, single-line type annotation")
          next
        end
        code = match[1].to_s
        base = loc.start_offset + text.bytesize - code.bytesize
        begin
          type = code.include?("->") ? RBS::Parser.parse_method_type(code, require_eof: true) : RBS::Parser.parse_type(code, require_eof: true)
          # MethodType#each_type skips bounds. Collect the same
          # positions as in a handwritten signature.
          references = [] #: Array[RBS::Types::Alias]
          collect_aliases(type, references) if type
          # Steep reads its own assertions without rbs-inline's map.
          leading = loc.start_line_slice.byteslice(0, loc.start_column).to_s.strip.empty?
          inline = enabled && leading && (text.match?(/\A#\s*@rbs\b/) || (text.start_with?("#:") && type.is_a?(RBS::MethodType)))
          if imports && !inline && references.any? { _1.name.name == @name.name && !_1.name.absolute? }
            refuse(path, loc.start_line, "a use directive may redirect the alias", "qualify it in the type comment")
          else
            context = comment_context(path, base)
            references.sort_by { _1.location&.start_pos || 0 }.each { comment_type(path, _1, base, imports, context) }
          end
        rescue RBS::ParsingError
          refuse(path, loc.start_line, "cannot parse the type comment", "write the type on one line")
        end
      end
    end

    # Steep resolves # $ in its lexical context, independently of
    # rbs-inline imports. An argument at the root needs no parentheses
    # but nested replacements must keep the original precedence.
    # @rbs path: String
    # @rbs loc: Prism::Location
    # @rbs code: String
    # @rbs offsets: Array[Integer]
    def application(path, loc, code, offsets) #: void
      args = TypeArguments.parse(code)
      if !args || !@before.type_argument_sites.key?(path)
        return refuse(path, loc.start_line, "cannot read the explicit type arguments", "write a complete # $ list after a checked call")
      end
      contexts = offsets.map { comment_context(path, _1) }.uniq
      base = loc.end_offset - code.bytesize
      start = edits.size
      args.each do |arg|
        uses = [] #: Array[RBS::Types::Alias]
        collect_aliases(arg, uses)
        uses.sort_by { _1.location&.start_pos || 0 }.each do |use|
          next unless use.name.name == @name.name
          if contexts.map { @resolver.resolve(use.name, context: _1) == @name }.uniq.size > 1
            return refuse(path, loc.start_line, "more than one namespace can bind the explicit type arguments", "move the checked call to a separate line")
          end
          comment_type(path, use, base, nil, contexts.first, use.equal?(arg))
        end
      end
      return if start == edits.size
      updated = code.b
      edits.drop(start).reverse_each { |e| updated[(e.from - base)...(e.to - base)] = e.text.b }
      unless TypeArguments.parse(updated.force_encoding(code.encoding))&.size == args.size
        refuse(path, loc.start_line, "the explicit type argument list would change shape", "expand the type arguments first")
      end
    end

    # @rbs path: String
    # @rbs offset: Integer
    def comment_context(path, offset) #: RBS::Resolver::context
      context = nil #: RBS::Resolver::context
      node = @source.tree(path).value #: Prism::Node
      while (inner = node.compact_child_nodes.find { _1.location.start_offset <= offset && offset < _1.location.end_offset })
        node = inner
        if node.is_a?(Prism::ClassNode) || node.is_a?(Prism::ModuleNode)
          owner = RBS::TypeName.parse(node.constant_path.slice)
          # A bare declaration names a child of its lexical owner. A
          # qualified path can resolve through a module or class alias.
          if context && !owner.absolute? && owner.namespace.empty?
            outer = context[1]
            owner = RBS::TypeName.new(namespace: outer.to_namespace, name: owner.name) if outer
            context = [context, (outer && @resolver.resolve_namespace(owner, context: nil)) || false]
          else
            context = [context, @resolver.resolve_namespace(owner, context: context) || false]
          end
        end
      end
      context
    end

    # @rbs path: String
    # @rbs type: RBS::Types::Alias
    # @rbs base: Integer
    # @rbs imports: RBS::Environment::UseMap?
    # @rbs context: RBS::Resolver::context
    # @rbs bare: bool
    def comment_type(path, type, base, imports, context, bare = false) #: void
      return unless type.name.name == @name.name
      location = type.location or return refuse(path, 0, "the alias has no source range", "use a handwritten type")
      target = imports&.resolve?(type.name) || type.name
      resolved = @resolver.resolve(target, context: context)
      unless resolved && type.args.empty?
        return refuse(path, @source.text(path).byteslice(0, base).to_s.count("\n") + 1, "the alias #{type.name} is unresolved", "use the absolute RBS name")
      end
      return unless resolved == @name
      if location.start_line != location.end_line
        return refuse(path, @source.text(path).byteslice(0, base).to_s.count("\n") + location.start_line, "the alias spans comments", "write its qualified name on one line")
      end
      replace(path, location, base, "comment", bare)
    end
  end
end
