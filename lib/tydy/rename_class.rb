# frozen_string_literal: true
# rbs_inline: enabled

require "fileutils"

module Tydy
  # A class or a module renamed in its namespace: every Ruby reference that
  # resolves to it, the way a constant's rename resolves them; every type
  # name in the project's own RBS that resolves to it; the type names in
  # rbs-inline comments, when no other class has the same last name; and,
  # with `--move-file`, the files named after it with the requires that name
  # them. An autoloader finds a class by its file's name, so a file named
  # after the class refuses the rename unless it moves.
  class RenameClass < Constant
    # @rbs @move: bool
    # @rbs @renames: Array[[String, String]]
    # @rbs @calls: Calls
    # @rbs @defined: bool
    # @rbs @new_is_parameter: bool
    # @rbs @import_capture: Hash[String, bool?]
    # @rbs @prior_import: Hash[String, RBS::TypeName?]

    attr_reader :renames #: Array[[String, String]]

    # @rbs calls: Calls
    # @rbs source: Source
    # @rbs hierarchy: Hierarchy
    # @rbs old: String
    # @rbs new: String
    # @rbs move: bool
    def initialize(calls, source, hierarchy, old:, new:, move: false) #: void
      @move = move
      @renames = []
      @defined = false
      @new_is_parameter = false
      @import_capture = {}
      @prior_import = {}
      @calls = calls
      super(calls, source, hierarchy, old: old, new: new)
    end

    # Writes the edits, then moves the files, and gives back each file's
    # text before, by its path before.
    def write #: Hash[String, String]
      before = super
      renames.each do |from, to|
        before[from] ||= File.binread(File.join(@source.root, from))
        FileUtils.mkdir_p(File.dirname(File.join(@source.root, to)))
        File.rename(File.join(@source.root, from), File.join(@source.root, to))
      end
      renames.map { File.dirname(File.join(@source.root, _1[0])) }.uniq.sort_by { -_1.size }.each { Dir.rmdir(_1) if Dir.empty?(_1) }
      before
    end

    # Puts the files back where they were, with their text before.
    # @rbs before: Hash[String, String]
    def put_back(before) #: void
      renames.each { |from, to| File.delete(File.join(@source.root, to)) if File.exist?(File.join(@source.root, to)) && from != to }
      before.each do |file, text|
        FileUtils.mkdir_p(File.dirname(File.join(@source.root, file)))
        File.binwrite(File.join(@source.root, file), text)
      end
    end

    # Each call and each diagnostic after the write, against the ones before
    # with the old name read as the new one and each moved file at its new
    # path. A rename edits names within a line, so lines compare.
    # @rbs before: Calls
    # @rbs after: Calls
    def differences(before, after) #: Array[[String, Integer, Integer]]
      a = keys(before, true)
      b = keys(after, false)
      (a.keys | b.keys).filter_map { |k| [k, a[k].to_i, b[k].to_i] unless a[k] == b[k] }
    end

    private

    # @rbs calls: Calls
    # @rbs renamed: bool
    def keys(calls, renamed) #: Hash[String, Integer]
      paths = renames.to_h
      read = ->(text) { renamed ? renamed(text) : fresh(text) }
      list = calls.each_call.map do |c|
        path = renamed ? paths.fetch(c.path, c.path) : c.path
        line = renamed ? line_after(c.path, c.line) : c.line
        [path, line, c.name, c.kind, read.(c.receiver_type), read.(c.data["return_type"]), c.decls.map { read.(_1) }.sort].to_s
      end
      list += calls.diagnostics.map do |path, d|
        line = d.dig("start", "line")
        [renamed ? paths.fetch(path, path) : path, renamed ? line_after(path, line) : line, d["code"], read.(d["message"].to_s)].to_s
      end
      list.tally
    end

    # The line that a line of the code before is on after the write.
    # @rbs _path: String
    # @rbs line: Integer?
    def line_after(_path, line) #: Integer?
      line
    end

    # @rbs text: String?
    def fresh(text) #: String?
      text && Calls.comparable(text)
    end

    # @rbs text: String?
    def renamed(text) #: String?
      full = @old.to_s.delete_prefix("::")
      fresh(text&.gsub(/(?<![\w:])(::)?#{Regexp.escape(full)}(?!\w)/) { "#{$1}#{full.sub(/\w+\z/, @new)}" })
    end

    def rename_destination #: RBS::TypeName?
      RBS::TypeName.new(namespace: @old.namespace, name: @new.to_sym)
    end

    def plan #: void
      return unless valid_name?
      entry = @env.class_decls[@old] or return refuse("", 0, "#{@old} is not a class or a module in the RBS")
      own = @own_sig.map { File.expand_path(_1, @source.root) }
      entry.each_decl do |decl|
        file = decl.location&.buffer&.name.to_s
        refuse(relative(file), decl.location&.start_line || 0, "#{@old} is declared by a library, which tydy does not change") unless own.include?(File.expand_path(file, @source.root))
      end
      return unless blockers.empty?
      if destination = rename_destination
        return unless free?
        if @env.class_alias_decls.key?(destination)
          return refuse("", 0, "#{destination} is already an RBS alias", "choose another name")
        end
      end
      @own_sig.each { signatures_in(relative(_1)) }
      @read.each { ruby(_1) }
      defined
      comments
      unread
      files
    end

    def valid_name? #: bool
      return true if @new.match?(/\A[A-Z][A-Za-z0-9_]*\z/)
      !!refuse("", 0, "#{@new} is not a constant name")
    end

    # Every type name in a signature file that resolves to the class.
    # @rbs path: String
    def signatures_in(path) #: void
      _, directives, decls = RBS::Parser.parse_signature(File.binread(File.join(@source.root, path)))
      declarations_in(path, RBS::Resolver::TypeNameResolver.build(@env), directives, decls)
    rescue RBS::ParsingError
      refuse(path, 0, "the signature file does not parse")
    end

    # A wildcard may mask an outer type with the same name. Resolve
    # in directive order while retaining the binary parser's byte spans.
    # @rbs path: String
    # @rbs resolver: RBS::Resolver::TypeNameResolver
    # @rbs directives: Array[RBS::AST::Directives::t]
    # @rbs decls: Array[RBS::AST::Declarations::t]
    def declarations_in(path, resolver, directives, decls) #: void
      uses = directives.filter_map { |dir| dir if dir.is_a?(RBS::AST::Directives::Use) }
      if uses.empty? || directives.any? { _1.is_a?(RBS::AST::Directives::ResolveTypeNames) && !_1.value }
        decls.each { declaration(path, _1, nil, resolver) }
        return
      end
      return unless imports_allow_edit?(path, uses, resolver)
      table = TypeImports.table(@env)
      _, resolved = @env.resolve_signature(resolver, table.compute_children, directives, decls)
      if destination = rename_destination
        @prior_import[path] = import_for(uses, table)
        # A later wildcard can start selecting the new name instead of
        # an existing alias. Check which clause wins in the new table.
        table.known_types.delete(@old)
        table.known_types.add(destination)
        selected = import_for(uses, table.compute_children)
        # A nil entry leaves the name to ordinary lexical lookup.
        @import_capture[path] = selected && selected == destination
      end
      resolved.each { declaration(path, _1, nil, resolver) }
    end

    # @rbs path: String
    # @rbs uses: Array[RBS::AST::Directives::Use]
    # @rbs resolver: RBS::Resolver::TypeNameResolver
    # @rbs first_line: Integer?
    # @rbs base: Integer
    def imports_allow_edit?(path, uses, resolver, first_line = nil, base = 0) #: bool
      uses.each do |directive|
        directive.clauses.each do |clause|
          target = import_target(clause, resolver)
          next unless target.path.first(@old.to_namespace.path.size) == @old.to_namespace.path
          if clause.is_a?(RBS::AST::Directives::Use::SingleClause) &&
              target == @old.to_namespace && (destination = rename_destination) &&
              clause.new_name != destination.name && (span = clause.location&.[](:type_name)) &&
              span.start_line == span.end_line
            # The imported key must remain the same, even if a later
            # wildcard or alias would otherwise win under the new name.
            replacement = destination.to_s
            replacement += " as #{clause.type_name.name}" unless clause.new_name
            edit_text(path, base + span.start_pos, base + span.end_pos, replacement, first_line ? "comment" : "signature")
            next
          end
          line = (first_line || 1) + (clause.location&.start_line || 1) - 1
          refuse(path, line, "an RBS use directive names #{@old}", "remove or change the import first")
          return false
        end
      end
      true
    end

    # Resolve the owner of a direct import. Its leaf may itself be a
    # declaration alias that keeps its name when the underlying class moves.
    # @rbs clause: RBS::AST::Directives::Use::clause
    # @rbs resolver: RBS::Resolver::TypeNameResolver
    def import_target(clause, resolver) #: RBS::Namespace
      if clause.is_a?(RBS::AST::Directives::Use::WildcardClause)
        return clause.namespace.absolute!
      end

      TypeImports.target(clause.type_name, resolver).to_namespace
    end

    # @rbs uses: Array[RBS::AST::Directives::Use]
    # @rbs table: RBS::Environment::UseMap::Table
    def import_for(uses, table) #: RBS::TypeName?
      TypeImports.map(uses, table).resolve?(RBS::TypeName.parse(@new))
    end

    # MethodType#each_type omits parameter bounds. Resolve these in
    # the same lexical context as the declaration that owns them.
    # @rbs path: String
    # @rbs params: Array[RBS::AST::TypeParam]
    # @rbs context: RBS::Resolver::context
    # @rbs resolver: RBS::Resolver::TypeNameResolver
    def parameter_types(path, params, context, resolver) #: void
      params.each do |param|
        [param.upper_bound_type, param.lower_bound_type, param.default_type].compact.each do |bound|
          type(path, bound, context, resolver)
        end
      end
    end

    # The left side of a declaration belongs to its lexical owner,
    # even where the right side resolves through an import.
    # @rbs path: String
    # @rbs name: RBS::TypeName
    # @rbs location: RBS::Location?
    # @rbs context: RBS::Resolver::context
    def declaration_name(path, name, location, context) #: RBS::TypeName
      full = name.with_prefix(innermost(context)&.to_namespace || RBS::Namespace.root)
      if full == @old
        name_at(path, location)
      else
        prefix_at(path, location, full)
      end
      full
    end

    # @rbs path: String
    # @rbs decl: untyped
    # @rbs context: RBS::Resolver::context
    # @rbs resolver: RBS::Resolver::TypeNameResolver
    def declaration(path, decl, context, resolver) #: void
      owner_parameter = @new_is_parameter
      case decl
      when RBS::AST::Declarations::Class, RBS::AST::Declarations::Module,
           RBS::AST::Declarations::Interface, RBS::AST::Declarations::TypeAlias
        @new_is_parameter = decl.type_params.any? { _1.name.to_s == @new }
      when RBS::AST::Declarations::Constant, RBS::AST::Declarations::Global,
           RBS::AST::Members::ClassInstanceVariable, RBS::AST::Members::ClassVariable, RBS::AST::Members::Extend
        @new_is_parameter = false
      when RBS::AST::Members::AttrReader, RBS::AST::Members::AttrWriter, RBS::AST::Members::AttrAccessor
        @new_is_parameter = false unless decl.kind == :instance
      end
      case decl
      when RBS::AST::Declarations::Class, RBS::AST::Declarations::Module
        full = declaration_name(path, decl.name, decl.location&.[](:name), context)
        if decl.is_a?(RBS::AST::Declarations::Class) && (parent = decl.super_class)
          type_name(path, parent.name, parent.location&.[](:name), context, resolver)
          parent.args.each { type(path, _1, context, resolver) }
        end
        inner = [context, full] #: RBS::Resolver::context
        if decl.is_a?(RBS::AST::Declarations::Module)
          # A module's self types resolve inside the new nesting,
          # unlike a class's superclass, which resolves outside it.
          decl.self_types.each do |constraint|
            type_name(path, constraint.name, constraint.location&.[](:name), inner, resolver)
            if constraint.is_a?(RBS::AST::Declarations::Module::Self)
              constraint.args.each { type(path, _1, inner, resolver) }
            end
          end
        end
        parameter_types(path, decl.type_params, inner, resolver)
        decl.members.each { declaration(path, _1, inner, resolver) }
      when RBS::AST::Declarations::Interface
        declaration_name(path, decl.name, decl.location&.[](:name), context)
        parameter_types(path, decl.type_params, context, resolver)
        decl.members.each { declaration(path, _1, context, resolver) }
      when RBS::AST::Declarations::TypeAlias
        declaration_name(path, decl.name, decl.location&.[](:name), context)
        parameter_types(path, decl.type_params, context, resolver)
        type(path, decl.type, context, resolver)
      when RBS::AST::Declarations::Constant
        declaration_name(path, decl.name, decl.location&.[](:name), context)
        type(path, decl.type, context, resolver)
      when RBS::AST::Declarations::Global,
           RBS::AST::Members::InstanceVariable, RBS::AST::Members::ClassInstanceVariable, RBS::AST::Members::ClassVariable,
           RBS::AST::Members::AttrReader, RBS::AST::Members::AttrWriter, RBS::AST::Members::AttrAccessor
        type(path, decl.type, context, resolver)
      when RBS::AST::Members::MethodDefinition
        decl.overloads.each do |overload|
          # A singleton method has its own method parameters. Only
          # instance methods also see the enclosing declaration's.
          @new_is_parameter = (owner_parameter && decl.kind == :instance) || overload.method_type.type_params.any? { _1.name.to_s == @new }
          parameter_types(path, overload.method_type.type_params, context, resolver)
          overload.method_type.each_type { type(path, _1, context, resolver) }
        end
      when RBS::AST::Members::Include, RBS::AST::Members::Extend, RBS::AST::Members::Prepend
        type_name(path, decl.name, decl.location&.[](:name), context, resolver)
        decl.args.each { type(path, _1, context, resolver) }
      when RBS::AST::Declarations::ClassAlias, RBS::AST::Declarations::ModuleAlias
        declaration_name(path, decl.new_name, decl.location&.[](:new_name), context)
        type_name(path, decl.old_name, decl.location&.[](:old_name), context, resolver)
      end
    ensure
      @new_is_parameter = owner_parameter
    end

    # @rbs path: String
    # @rbs type: untyped
    # @rbs context: RBS::Resolver::context
    # @rbs resolver: RBS::Resolver::TypeNameResolver
    def type(path, type, context, resolver) #: void
      case type
      when RBS::Types::ClassInstance, RBS::Types::ClassSingleton, RBS::Types::Alias, RBS::Types::Interface
        type_name(path, type.name, type.location&.[](:name), context, resolver)
      end
      type.each_type { type(path, _1, context, resolver) } if type.respond_to?(:each_type)
    end

    # @rbs path: String
    # @rbs name: RBS::TypeName
    # @rbs location: untyped
    # @rbs context: RBS::Resolver::context
    # @rbs resolver: RBS::Resolver::TypeNameResolver
    def type_name(path, name, location, context, resolver) #: void
      if location && @import_capture[path] != false && location.source.split("::").first == @new && rename_destination
        if original = @prior_import[path] || captured_alias(context, @import_capture[path] == true)
          # A suffix might itself name the class or one of its types.
          # In that case rewrite the whole resolved path in one edit.
          if location.source != @new
            resolved = resolver.resolve(name, context: context)
            return refuse(path, location.start_line, "the RBS cannot resolve #{location.source}", "qualify the type first") unless resolved
            if resolved.split.first(@old.split.size) == @old.split
              return imported_type(path, resolved, location)
            end
          end
          edit_text(path, location.start_pos, location.start_pos + @new.bytesize, original.to_s, "signature")
          return
        end
      end
      # Resolution may have replaced this alias with the old class
      # it points to. The alias declaration itself carries that edit.
      return if location && (location.source == @new || location.source == "::#{@new}") && rename_destination
      if @import_capture.key?(path) && name.absolute?
        return imported_type(path, name, location)
      end
      written = name.namespace.path + [name.name]
      return unless written.include?(@old.name)
      resolved = resolver.resolve(name, context: context)
      unless resolved
        return unless name.name == @old.name
        return refuse(path, location&.start_line || 0, "the RBS cannot resolve #{name}")
      end
      # A bare replacement could parse as a type variable. Write
      # the full path only at a site exposed to that binder.
      if @new_is_parameter && !name.absolute? && written.first == @old.name && resolved.split.first(@old.split.size) == @old.split
        return imported_type(path, resolved, location)
      end
      return name_at(path, location) if resolved == @old
      prefix_at(path, location, resolved)
    end

    # The existing resolver normalizes an alias to its target. Keep
    # the alias itself by qualifying the first binding found beyond
    # the namespace that is about to introduce the new class.
    # @rbs context: RBS::Resolver::context
    # @rbs hidden: bool
    def captured_alias(context, hidden) #: RBS::TypeName?
      loop do
        scope = innermost(context)&.to_namespace || RBS::Namespace.root
        candidate = RBS::TypeName.new(namespace: scope, name: @new.to_sym)
        return hidden ? candidate : nil if @env.class_alias_decls.key?(candidate)
        hidden = true if scope == @old.namespace
        return nil unless context
        context = context.first
      end
    end

    # Use the resolved path for the replacement and the original
    # location for its extent. An alias can be just one character.
    # @rbs path: String
    # @rbs name: RBS::TypeName
    # @rbs location: RBS::Location?
    def imported_type(path, name, location) #: void
      full = name.namespace.path + [name.name]
      old = @old.to_namespace.path
      rename = full.first(old.size) == old
      return unless rename || @import_capture[path]
      return refuse(path, 0, "an imported type has no location", "name the type explicitly") unless location
      if rename
        full[old.size - 1] = @new.to_sym
      elsif location.source.split("::").first != @new
        return
      end
      edit_text(path, location.start_pos, location.end_pos, "::" + full.join("::"), "signature")
    end

    # The class's name where it is the namespace of a longer name, such as
    # Round in ::Round::Spread. The written name is the tail of the resolved
    # one. Count from the source because RBS can have expanded
    # a relative declaration to an absolute name during resolution.
    # @rbs path: String
    # @rbs location: RBS::Location?
    # @rbs resolved: RBS::TypeName
    def prefix_at(path, location, resolved) #: void
      return unless location
      old = @old.namespace.path + [@old.name]
      full = resolved.namespace.path + [resolved.name]
      return unless full.size > old.size && full.first(old.size) == old
      text = location.source
      written = text.delete_prefix("::").split("::")
      index = old.size - 1 - (full.size - written.size)
      return if index.negative?
      offset = text.start_with?("::") ? 2 : 0
      written.first(index).each { offset += _1.bytesize + 2 }
      from = location.start_pos + offset
      stop = from + @old.name.to_s.bytesize
      return refuse(path, location.start_line, "the name #{text} does not hold #{@old.name} where it resolves to") unless text.byteslice(offset, stop - from) == @old.name.to_s
      edit(path, from, stop, "signature")
    end

    # The last name of a written type name, which is the class's own.
    # @rbs path: String
    # @rbs location: untyped
    def name_at(path, location) #: void
      return unless location
      stop = location.end_pos
      text = File.binread(File.join(@source.root, path))
      from = stop - name.bytesize
      return refuse(path, location.start_line, "the name does not end with #{name}") unless text.byteslice(from, name.bytesize) == name
      edit(path, from, stop, "signature")
    end

    # @rbs path: String
    # @rbs node: Prism::Node
    # @rbs context: RBS::Resolver::context
    def walk(path, node, context) #: void
      if (node.is_a?(Prism::ClassNode) || node.is_a?(Prism::ModuleNode)) && !@unknown && defined_name(node.constant_path, context) == @old
        @defined = true
      end
      super
    end

    # A class the project's RBS declares and its Ruby never opens or sets is a
    # library's, such as a stub of what the project calls.
    def defined #: void
      return if @defined || @edits.any? { _1.why == "def" }
      refuse("", 0, "#{@old} is not opened in the project's Ruby, so its RBS describes a library", "rename it in the library")
    end

    # rbs-inline writes the types of its comments into the declaration of
    # the class the comment sits in, so a name in a comment resolves in the
    # nesting of that class, the way the RBS resolves it.
    def comments #: void
      resolver = RBS::Resolver::TypeNameResolver.build(@env)
      @read.each do |path|
        text = @source.text(path)
        entries = @source.tree(path).comments.filter_map { |entry| entry if entry.is_a?(Prism::InlineComment) }
        argument_comments(path, entries, resolver)
        next unless entries.any? { _1.location.slice.chomp == "# rbs_inline: enabled" }
        groups = @source.comment_groups(path)
        use_groups, annotations = groups.partition { TypeImports.inline_source(_1.last) }
        uses = use_groups.filter_map do |location, body|
          source = TypeImports.inline_source(body)
          next unless source
          directive = inline_import(path, location.start_line, body)
          base = location.start_offset + body.bytesize - source.bytesize
          directive if directive && imports_allow_edit?(path, [directive], resolver, location.start_line, base)
        end
        imports = TypeImports.map(uses, TypeImports.table(@env).compute_children) unless uses.empty?
        annotations.each do |location, annotation|
          trailing = !location.start_line_slice.byteslice(0, location.start_column).to_s.strip.empty?
          marker = trailing ? /\A#:\s/ : /\A#\s*(?:[:\[]|@rbs\b)/
          next unless annotation.match?(marker)
          type_name_ends = inline_name_ends(annotation)
          annotation.to_enum(:scan, /(?<![\w:])(?:::)?(?:[A-Z]\w*::)*#{Regexp.escape(name)}\b/).each do
            match = Regexp.last_match or next
            stop = annotation[0, match.end(0).to_i].to_s.bytesize
            next unless type_name_ends.include?(stop)
            comment(path, text, location.start_offset + stop, match[0].to_s, resolver, imports)
          end
        end
      end
    end

    # Steep attaches # $ to a call's selector line and resolves its
    # arguments in the Ruby namespace without the rbs-inline imports.
    # @rbs path: String
    # @rbs entries: Array[Prism::InlineComment]
    # @rbs resolver: RBS::Resolver::TypeNameResolver
    def argument_comments(path, entries, resolver) #: void
      annotations = [] #: Array[[Prism::Location, String]]
      entries.each do |entry|
        code = TypeArguments.payload(entry.location.slice)
        annotations << [entry.location, code] if code && code.match?(/\b#{Regexp.escape(name)}\b/)
      end
      return if annotations.empty?

      selectors = TypeArguments.selectors(@source, path)
      annotations.each do |location, code|
        line = location.start_line
        calls = selectors[line]
        next unless calls
        contexts = calls.map { nesting_at(path, _1) }.uniq
        types = TypeArguments.parse(code)
        if !types || contexts.length != 1 || !(nesting = contexts.first)
          refuse(path, line, "the explicit type arguments cannot be resolved", "write one complete type application per selector line")
          next
        end
        base = location.end_offset - code.bytesize
        types.each do |type|
          type.map_type_name do |written, loc, _|
            resolved = resolver.resolve(written, context: nesting.first)
            if resolved && resolved.to_namespace.path.first(@old.to_namespace.path.size) == @old.to_namespace.path
              if span = loc&.[](:name)
                renamed = [*@old.namespace.path, @new.to_sym, *resolved.to_namespace.path.drop(@old.to_namespace.path.size)]
                edit_text(path, base + span.start_pos, base + span.end_pos, "::" + renamed.join("::"), "comment")
              else
                refuse(path, line, "an explicit type argument has no name range", "qualify the argument first")
              end
            end
            written
          end
        end
      end
    end

    # Parsed type names come with their byte ranges. Use the lexical
    # ranges for older annotation forms the RBS parser cannot project.
    # @rbs annotation: String
    def inline_name_ends(annotation) #: Array[Integer]
      payload = annotation.sub(/\A#[ \t]*/, "").b
      parsed = inline_types(payload)
      if parsed
        offset = annotation.bytesize - payload.bytesize
        ends = [] #: Array[Integer]
        parsed.each do |type|
          type.map_type_name do |name, loc, _|
            span = loc&.[](:name)
            if span
              # Also consider an owner in a qualified name, as when
              # renaming Old in Old::Nested.
              span.source.b.to_enum(:scan, /[A-Z]\w*/).each do
                finish = Regexp.last_match&.end(0)
                ends << offset + span.start_pos + finish if finish
              end
            end
            name
          end
        end
        return ends
      end

      offset = annotation[/\A#\s*:/]&.bytesize || 1
      RBS::Parser.lex(annotation.byteslice(offset..).to_s.b).value.filter_map do |token|
        offset + token.location.end_pos if token.type == :tUIDENT
      end
    end

    # @rbs payload: String
    def inline_types(payload) #: Array[RBS::Types::t]?
      range = 0...payload.bytesize
      parsed = begin
        RBS::Parser.parse_inline_leading_annotation(payload, range)
      rescue RBS::ParsingError
        RBS::Parser.parse_inline_trailing_annotation(payload, range)
      end
      case parsed
      when RBS::AST::Ruby::Annotations::ReturnTypeAnnotation
        [parsed.return_type]
      when RBS::AST::Ruby::Annotations::NodeTypeAssertion, RBS::AST::Ruby::Annotations::InstanceVariableAnnotation
        [parsed.type]
      when RBS::AST::Ruby::Annotations::ParamTypeAnnotation, RBS::AST::Ruby::Annotations::SplatParamTypeAnnotation,
           RBS::AST::Ruby::Annotations::DoubleSplatParamTypeAnnotation
        [parsed.param_type]
      when RBS::AST::Ruby::Annotations::TypeApplicationAnnotation
        parsed.type_args
      when RBS::AST::Ruby::Annotations::ColonMethodTypeAnnotation
        inline_method_types(parsed.method_type)
      when RBS::AST::Ruby::Annotations::MethodTypesAnnotation
        parsed.overloads.flat_map { inline_method_types(_1.method_type) }
      end
    rescue RBS::ParsingError
      nil
    end

    # @rbs method: RBS::MethodType
    def inline_method_types(method) #: Array[RBS::Types::t]
      method.type_params.flat_map { [_1.upper_bound_type, _1.lower_bound_type, _1.default_type].compact } +
        method.each_type.to_a
    end

    # @rbs path: String
    # @rbs text: String
    # @rbs stop: Integer
    # @rbs written: String
    # @rbs resolver: RBS::Resolver::TypeNameResolver
    # @rbs imports: RBS::Environment::UseMap?
    def comment(path, text, stop, written, resolver, imports) #: void
      line = text.byteslice(0, stop).to_s.count("\n") + 1
      nesting = nesting_at(path, stop) or return refuse(path, line, "#{written} in an rbs-inline comment sits in a class the RBS does not know", "rename it there by hand")
      context = nesting.first
      type_name = RBS::TypeName.parse(written)
      imported = imports&.resolve?(type_name)
      resolved = resolver.resolve(imported || type_name, context: context)
      return refuse(path, line, "the RBS cannot resolve #{written} in an rbs-inline comment", "rename it there by hand") unless resolved
      return unless resolved == @old
      if imported && (destination = rename_destination)
        edit_text(path, stop - written.bytesize, stop, destination.to_s, "comment")
      else
        edit(path, stop - name.bytesize, stop, "comment")
      end
    end

    # The nesting of the classes and modules around an offset, or nil when
    # one of them is not in the RBS.
    # @rbs path: String
    # @rbs offset: Integer
    def nesting_at(path, offset) #: [RBS::Resolver::context]?
      context = nil #: RBS::Resolver::context
      node = @source.tree(path).value #: Prism::Node
      while (inner = node.compact_child_nodes.find { _1.location.start_offset <= offset && offset < _1.location.end_offset })
        if inner.is_a?(Prism::ClassNode) || inner.is_a?(Prism::ModuleNode)
          owner = defined_name(inner.constant_path, context) or return nil
          context = [context, owner]
        end
        node = inner
      end
      [context]
    end

    # A file the checker did not read, such as a test, names the class by a
    # path that its syntax settles, or refuses. A constant of its own with the
    # class's name refuses too, since it may stand for the class or hide it.
    def unread #: void
      settle = Unread.new(@source, @env)
      (@source.ruby_paths - @read).each do |path|
        next unless @source.text(path).b.match?(/\b#{Regexp.escape(name)}\b/n)
        paths = Set[] #: Set[Integer]
        @source.each_visit(path) do |v|
          node = v.node
          case node
          when Prism::ClassNode, Prism::ModuleNode
            next unless node.constant_path.slice.split("::").last == name
            paths << node.constant_path.location.start_offset
            unread_name(path, node)
          when Prism::ConstantReadNode, Prism::ConstantPathNode
            next if node.name.to_s != name || paths.include?(node.location.start_offset)
            found = settle.constant(v, node)
            next unread_name(path, node) unless found
            at = node.is_a?(Prism::ConstantPathNode) ? node.name_loc : node.location
            edit(path, at.start_offset, at.end_offset, "reference") if found == @old.to_s
          when Prism::ConstantWriteNode, Prism::ConstantOrWriteNode, Prism::ConstantAndWriteNode, Prism::ConstantOperatorWriteNode,
               Prism::ConstantTargetNode, Prism::ConstantPathTargetNode
            unread_name(path, node) if node.name.to_s == name
          when Prism::SymbolNode, Prism::StringNode
            unread_name(path, node) if names?(node.unescaped)
          end
        end
      end
      unread_text(@source.template_paths)
    end

    # @rbs path: String
    # @rbs node: Prism::Node
    def unread_name(path, node) #: void
      refuse(path, node.location.start_line, "#{name} in a file the type checker did not read", "rename it there by hand, or check the file")
    end

    # A file named after the class, which an autoloader reads by its name.
    def files #: void
      old_base = underscore(name)
      new_base = underscore(@new)
      paths = (@source.ruby_paths + @own_sig.map { relative(_1) }).select { File.basename(_1, ".*") == old_base }
      return if paths.empty?
      unless @move
        return refuse(paths.first.to_s, 1, "#{paths.first} is named after #{name}, and an autoloader finds the class by it", "pass --move-file to move it")
      end
      paths.each do |path|
        to = File.join(File.dirname(path), new_base + File.extname(path))
        to = to.delete_prefix("./")
        next refuse(path, 1, "#{to} exists already") if File.exist?(File.join(@source.root, to))
        @renames << [path, to]
      end
      nested(paths, old_base, new_base)
      requires(old_base, new_base)
    end

    # The folder beside a moved file that holds the classes nested in it
    # (lib/round/spread.rb, sig/round/spread.rbs) moves too, so an
    # autoloader still finds them.
    # @rbs paths: Array[String]
    # @rbs old_base: String
    # @rbs new_base: String
    def nested(paths, old_base, new_base) #: void
      paths.map { File.dirname(_1) }.uniq.each do |dir|
        folder = File.join(dir, old_base).delete_prefix("./")
        Dir.glob("**/*", base: File.join(@source.root, folder)).sort.each do |rest|
          from = File.join(folder, rest)
          next unless File.file?(File.join(@source.root, from))
          to = File.join(dir, new_base, rest).delete_prefix("./")
          next refuse(from, 1, "#{to} exists already") if File.exist?(File.join(@source.root, to))
          @renames << [from, to]
        end
      end
    end

    # require and require_relative strings that end in the old file name.
    # @rbs old_base: String
    # @rbs new_base: String
    def requires(old_base, new_base) #: void
      @read.each do |path|
        @source.tree(path).value.breadth_first_search do |node|
          if node.is_a?(Prism::CallNode) && node.receiver.nil? && %i[require require_relative].include?(node.name)
            arg = node.arguments&.arguments&.first
            if arg.is_a?(Prism::StringNode) && (loc = arg.content_loc) && arg.unescaped == loc.slice
              parts = arg.unescaped.split("/")
              last = parts.rindex(old_base)
              # a file named after the class, or one in the folder beside it
              if last && (last == parts.size - 1 || (last == parts.size - 2 && @renames.size > 1))
                from = loc.start_offset + parts.first(last).sum { _1.bytesize + 1 }
                edit_text(path, from, from + old_base.bytesize, new_base, "require")
              end
            end
          end
          false
        end
      end
    end

    # @rbs path: String
    # @rbs from: Integer
    # @rbs to: Integer
    # @rbs text: String
    # @rbs why: String
    def edit_text(path, from, to, text, why) #: void
      @edits << Rename::Edit.new(path: path, from: from, to: to, text: text, why: why)
    end

    # @rbs word: String
    def underscore(word) #: String
      word.gsub(/([A-Z]+)([A-Z][a-z])/, '\1_\2').gsub(/([a-z\d])([A-Z])/, '\1_\2').downcase
    end
  end
end
