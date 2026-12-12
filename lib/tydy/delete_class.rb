# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # A class or a module that nothing names, removed: each place the project's
  # Ruby opens it, each declaration in the project's RBS, a file that holds
  # nothing else, and the requires of that file. A rename of the class finds
  # every place the name occurs, so a reference outside the class's own
  # bodies, a literal that names it, a nested class, or a file the type
  # checker did not read refuses the delete.
  class DeleteClass < RenameClass
    # @rbs @bodies: Array[[String, Prism::Node]]
    # @rbs @gone: Array[String]

    # The files the delete removes.
    attr_reader :gone #: Array[String]

    # @rbs calls: Calls
    # @rbs source: Source
    # @rbs hierarchy: Hierarchy
    # @rbs old: String
    def initialize(calls, source, hierarchy, old:) #: void
      @bodies = []
      @gone = []
      super(calls, source, hierarchy, old: old, new: "TydyDeleted", move: true)
    end

    # Lines whose diagnostics go with the code, by path.
    def removed #: Hash[String, Range[Integer]]
      spans = {} #: Hash[String, Range[Integer]]
      edits.each do |e|
        next unless e.text.empty?
        text = File.binread(File.join(@source.root, e.path))
        first = text.byteslice(0, e.from).to_s.count("\n") + 1
        last = text.byteslice(0, e.to).to_s.count("\n")
        old = spans.fetch(e.path, nil)
        spans[e.path] = old ? ([old.begin, first].min..[old.end, last].max) : (first..last)
      end
      gone.each { spans[_1] = 1..(File.binread(File.join(@source.root, _1)).count("\n") + 1) }
      spans
    end

    # Writes the edits, then removes the files that hold nothing else.
    def write #: Hash[String, String]
      before = {} #: Hash[String, String]
      gone.each { before[_1] = File.binread(File.join(@source.root, _1)) }
      edits.reject { gone.include?(_1.path) }.group_by(&:path).each do |file, list|
        full = File.join(@source.root, file)
        text = File.binread(full)
        before[file] = text
        out = text.dup
        list.sort_by { [-_1.from, -_1.to] }.each { |e| out[e.from...e.to] = e.text }
        File.binwrite(full, out)
      end
      gone.each { File.delete(File.join(@source.root, _1)) }
      before
    end

    # @rbs before: Hash[String, String]
    def put_back(before) #: void
      before.each do |file, text|
        FileUtils.mkdir_p(File.dirname(File.join(@source.root, file)))
        File.binwrite(File.join(@source.root, file), text)
      end
    end

    private

    # @rbs path: String
    # @rbs node: Prism::Node
    # @rbs context: RBS::Resolver::context
    def walk(path, node, context) #: void
      if (node.is_a?(Prism::ClassNode) || node.is_a?(Prism::ModuleNode)) && !@unknown && defined_name(node.constant_path, context) == @old
        @bodies << [path, node]
      end
      super
    end

    # A wildcard may mask an outer type with the same name. Resolve
    # in directive order while retaining the binary parser's byte spans.
    # @rbs path: String
    # @rbs resolver: RBS::Resolver::TypeNameResolver
    # @rbs directives: Array[RBS::AST::Directives::t]
    # @rbs decls: Array[RBS::AST::Declarations::t]
    def declarations_in(path, resolver, directives, decls) #: void
      return super unless directives.any? { _1.is_a?(RBS::AST::Directives::Use) }
      return super if directives.any? { _1.is_a?(RBS::AST::Directives::ResolveTypeNames) && !_1.value }
      directives.each do |directive|
        next unless directive.is_a?(RBS::AST::Directives::Use)
        directive.clauses.each do |clause|
          imported = case clause
                     when RBS::AST::Directives::Use::SingleClause then clause.type_name.absolute! == @old
                     when RBS::AST::Directives::Use::WildcardClause then clause.namespace.absolute! == @old.to_namespace
                     end
          if imported
            return refuse(path, clause.location&.start_line || 0, "an RBS use directive names #{@old}",
              "remove or change the import first")
          end
        end
      end
      table = RBS::Environment::UseMap::Table.new
      table.known_types.merge(@env.class_decls.keys)
      table.known_types.merge(@env.class_alias_decls.keys)
      table.known_types.merge(@env.type_alias_decls.keys)
      table.known_types.merge(@env.interface_decls.keys)
      _, resolved = @env.resolve_signature(resolver, table.compute_children, directives, decls)
      resolved.each { |decl| imported_bounds(path, decl, resolver) }
      super(path, resolver, directives, resolved)
    end

    # A resolved name can be longer than its written alias. Deletion
    # only needs the original span to test whether the reference is
    # inside a disappearing declaration. No name is rewritten here.
    # @rbs path: String
    # @rbs name: RBS::TypeName
    # @rbs location: RBS::Location?
    # @rbs context: RBS::Resolver::context
    # @rbs resolver: RBS::Resolver::TypeNameResolver
    def type_name(path, name, location, context, resolver) #: void
      return super unless name.absolute?
      return unless name == @old || name.namespace.path.first(@old.namespace.path.size + 1) == @old.namespace.path + [@old.name]
      return refuse(path, 0, "the RBS names #{@old} without a location", "remove the type first") unless location
      edit(path, location.start_pos, location.end_pos, "signature")
    end

    # MethodType#each_type omits bounds and defaults. Their names in
    # these resolved declarations already include the import context.
    # @rbs path: String
    # @rbs decl: untyped
    # @rbs resolver: RBS::Resolver::TypeNameResolver
    def imported_bounds(path, decl, resolver) #: void
      if decl.respond_to?(:type_params)
        decl.type_params.each do |param|
          [param.upper_bound_type, param.lower_bound_type, param.default_type].compact.each do |bound|
            type(path, bound, nil, resolver)
          end
        end
      end
      if decl.is_a?(RBS::AST::Members::MethodDefinition)
        decl.overloads.each { |overload| imported_bounds(path, overload.method_type, resolver) }
      elsif decl.respond_to?(:members)
        decl.members.each { |member| imported_bounds(path, member, resolver) }
      end
    end

    def plan #: void
      super
      found = edits
      @edits = []
      @renames = []
      return unless blockers.empty?
      nested = @env.class_decls.keys.find { _1 != @old && _1.namespace.path.first(@old.namespace.path.size + 1) == @old.namespace.path + [@old.name] }
      return refuse("", 0, "#{nested} is nested in #{@old}", "delete or move #{nested} first") if nested
      found.select { _1.why == "def" }.each do |e|
        @source.each_visit(e.path) do |v|
          n = v.node
          @bodies << [e.path, n] if n.is_a?(Prism::ConstantWriteNode) && n.name_loc.start_offset == e.from
        end
      end
      decls = own_decls
      return unless blockers.empty?
      found.each do |e|
        next if inside?(e, decls)
        case e.why
        when "require" then next
        when "signature", "comment" then refuse(e.path, line(e), "the RBS names #{@old}", "remove the type first")
        when "literal" then refuse(e.path, line(e), "a literal names #{@old}", "remove it first")
        else refuse(e.path, line(e), "the code names #{@old}", "remove the reference first")
        end
      end
      return unless blockers.empty?
      @bodies.each { |path, node| cut(path, node.location.start_offset, node.location.end_offset) }
      decls.each { |path, from, to| cut(path, from, to, signature: true) }
      emptied
    end

    # Each declaration of the class in the project's own signature files:
    # the path and the span of its text.
    def own_decls #: Array[[String, Integer, Integer]]
      entry = @env.class_decls[@old] or return []
      found = [] #: Array[[String, Integer, Integer]]
      entry.each_decl do |decl|
        loc = decl.location or next
        path = relative(loc.buffer.name.to_s)
        span = signature_span(path, decl, loc) or return []
        found << [path, span[0], span[2]]
      end
      found
    end

    # Whether an edit falls inside the class's own code, which goes with it.
    # @rbs e: Rename::Edit
    # @rbs decls: Array[[String, Integer, Integer]]
    def inside?(e, decls) #: bool
      @bodies.any? { |path, node| path == e.path && node.location.start_offset <= e.from && e.to <= node.location.end_offset } ||
        decls.any? { |path, from, to| path == e.path && from <= e.from && e.to <= to }
    end

    # @rbs e: Rename::Edit
    def line(e) #: Integer
      File.binread(File.join(@source.root, e.path)).byteslice(0, e.from).to_s.count("\n") + 1
    end

    # Removes the lines from `from` to `to`, with the comments above them,
    # when nothing else shares those lines.
    # @rbs path: String
    # @rbs from: Integer
    # @rbs to: Integer
    # @rbs why: String
    # @rbs signature: bool
    def cut(path, from, to, why = "def", signature: false) #: void
      text = File.binread(File.join(@source.root, path))
      start = (text.byteslice(0, from).to_s.rindex("\n") || -1) + 1
      stop = text.index("\n", to)
      stop = stop ? stop + 1 : text.bytesize
      unless text.byteslice(start, from - start).to_s.strip.empty? && text.byteslice(to, stop - to).to_s.strip.empty?
        return refuse(path, text.byteslice(0, from).to_s.count("\n") + 1, "#{@old} shares its lines with other code", "put it on lines of its own")
      end
      while !signature && start.positive?
        above = (text.byteslice(0, start - 1).to_s.rindex("\n") || -1) + 1
        break unless text.byteslice(above, start - above).to_s.strip.start_with?("#") && !text.byteslice(above, start - above).to_s.match?(/\A\s*#\s*(frozen_string_literal|rbs_inline|encoding):/)
        start = above
      end
      start -= 1 if start >= 2 && text.byteslice(start - 2, 2) == "\n\n"
      stop += 1 if start.zero? && text.byteslice(stop, 1) == "\n"
      # Reopenings can both claim the same blank separator. Deleting
      # it twice would cut the first byte of the surviving declaration.
      @edits.delete_if do |edit|
        next false unless edit.path == path && edit.from < stop && start < edit.to
        start = edit.from if edit.from < start
        stop = edit.to if edit.to > stop
        true
      end
      @edits << Rename::Edit.new(path: path, from: start, to: stop, text: "", why: why)
    end

    # A file left with nothing but comments goes, with each require of it.
    # A file named after the class that keeps other code refuses, because
    # an autoloader expects the class in it.
    def emptied #: void
      base = underscore(name)
      @edits.group_by(&:path).each do |path, list|
        text = File.binread(File.join(@source.root, path))
        out = text.dup
        list.sort_by { -_1.from }.each { |e| out[e.from...e.to] = "" }
        if out.lines.all? { _1.strip.empty? || _1.strip.start_with?("#") }
          @gone << path
        elsif File.basename(path, ".*") == base
          refuse(path, 1, "#{path} is named after #{@old} and holds other code", "move the other code out first")
        end
      end
      @edits.reject! { gone.include?(_1.path) }
      gone_requires
    end

    # A require statement alone on its line that loads a removed file.
    def gone_requires #: void
      stems = gone.select { _1.end_with?(".rb") }.map { _1.delete_suffix(".rb") }
      return if stems.empty?
      @read.each do |path|
        next if gone.include?(path)
        @source.tree(path).value.breadth_first_search do |node|
          if node.is_a?(Prism::CallNode) && node.receiver.nil? && %i[require require_relative].include?(node.name)
            arg = node.arguments&.arguments&.first
            if arg.is_a?(Prism::StringNode)
              wanted = node.name == :require_relative ? File.expand_path(arg.unescaped, File.dirname(File.join(@source.root, path))) : nil
              hit = stems.find do |stem|
                full = File.join(File.expand_path(@source.root), stem)
                wanted ? wanted == full : full.end_with?("/#{arg.unescaped}")
              end
              cut(path, node.location.start_offset, node.location.end_offset, "require") if hit
            end
          end
          false
        end
      end
    end
  end
end
