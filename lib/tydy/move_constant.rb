# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # A constant whose value is a literal, moved into another class: the
  # assignment with the comments above it goes to the top of that class's
  # body, the declaration to that class's RBS, and every reference becomes
  # the new path. References are found the way a constant's rename finds
  # them. A literal must mean the same in both locations. Reparse a
  # string at its destination because file directives and indentation
  # can change what Ruby builds from the same source lines.
  class MoveConstant < InlineConstant
    # @rbs @to: RBS::TypeName
    # @rbs @contexts: Hash[Prism::Node, RBS::Resolver::context]

    # @rbs calls: Calls
    # @rbs source: Source
    # @rbs hierarchy: Hierarchy
    # @rbs old: String
    # @rbs to: String
    def initialize(calls, source, hierarchy, old:, to:) #: void
      @to = RBS::TypeName.parse(to.start_with?("::") ? to : "::#{to}")
      contexts = {} #: Hash[Prism::Node, RBS::Resolver::context]
      @contexts = contexts.compare_by_identity
      super(calls, source, hierarchy, old: old)
    end

    # The constant after the move, as RBS names it.
    def moved #: String
      "#{@to}::#{name}"
    end

    # Ruby sets the constant when the file loads, and the checker does not
    # see which files load which, so a file that reads it from another file
    # now must load that one.
    def assumptions #: Array[Rename::Assumption]
      insertion = @edits.find { _1.why == "def" && !_1.text.empty? } or return []
      home = insertion.path
      loads = @references.map(&:first).uniq.reject { _1 == home }.map do |file|
        Rename::Assumption.new(path: file, line: 0, reason: "#{file} loads #{home}, where #{moved} is set now")
      end
      @references.each do |file, node|
        next unless file == home && node.location.start_offset < insertion.from
        loads << Rename::Assumption.new(path: file, line: node.location.start_line,
          reason: "the method runs only after #{moved} is set")
      end
      loads
    end

    private

    def plan #: void
      return refuse("", 0, "#{@old} is a class or a module", "move a constant that holds a value") if @env.class_decls.key?(@old)
      entry = @env.constant_decls[@old] or return refuse("", 0, "#{@old} has no constant declaration in the RBS")
      location = entry.decl.location or return refuse("", 0, "the declaration of #{@old} has no place in a file")
      declared_type = entry.decl.type
      sig = relative(location.buffer.name.to_s)
      return refuse(sig, location.start_line, "#{@old} is declared by a library, which tydy does not change") unless own?(sig)
      return refuse("", 0, "#{@old} is in #{@to} already") if @old.namespace == @to.to_namespace
      # The environment has resolved the type names it could find. An
      # unresolved relative name may gain a meaning in the destination.
      unresolved = [] #: Array[RBS::TypeName]
      declared_type.map_type_name do |type_name, _, _|
        unresolved << type_name unless type_name.absolute?
        type_name
      end
      unless unresolved.empty?
        return refuse(sig, location.start_line, "the type of #{@old} has unresolved names: #{unresolved.uniq.join(', ')}",
          "resolve those type names before moving the constant")
      end
      @read.each { ruby(_1) }
      @edits.each { refuse(_1.path, line_at(_1.path, _1.from), "#{name} is named by a literal there, which a move cannot carry") }
      @edits.clear
      unread
      return unless blockers.empty?
      return refuse("", 0, "#{@old} is set #{@assignments.size} times in the project's Ruby") unless @assignments.size == 1
      path, assignment = @assignments.fetch(0)
      value = assignment.value
      unless SAME.any? { value.is_a?(_1) } || (value.is_a?(Prism::StringNode) && !value.heredoc?)
        return refuse(path, value.location.start_line, "#{value.slice} is not a literal, so it may mean another thing in #{@to}", "move by hand")
      end
      return unless destination_free?
      body = destination or return
      groups = @source.comment_groups(path)
      annotation = inline_annotation(path, assignment, groups)
      return unless blockers.empty?
      remove_statement(path, assignment, annotation&.[](1))
      removal = @edits.last or return
      if groups.any? { |location, body| removal.from <= location.start_offset &&
          location.start_offset < removal.to && TypeImports.inline_source(body) }
        @edits.clear
        return refuse(path, assignment.location.start_line, "moving #{@old} would also move an rbs-inline use annotation",
          "separate the use annotation from the assignment with a blank line")
      end
      moved_text = @source.text(path).byteslice(removal.from...removal.to).to_s
      if annotation
        first, last, replacement = annotation
        moved_text[(first - removal.from)...(last - removal.from)] = replacement.b
      end
      header_gap(path)
      # Keep the resolved names and literal values when the declaration
      # enters a new scope. A short name there can refer to another type.
      type = declared_type.to_s
      insert(body, moved_text, type, !annotation.nil?)
      return unless blockers.empty?
      @references.each { |file, node| reference_edit(file, node) }
      if value.is_a?(Prism::StringNode) && !preserves_literal?(body.first, value)
        @edits.clear
        return refuse(body.first, body.last.location.start_line, "moving #{name} could change the string's contents, encoding or frozen state",
          "keep the constant here or match the file directives and literal indentation")
      end
      unless preserves_constant_locations?
        @edits.clear
        return
      end
      metadata = remove_signature(sig, entry.decl, location) or return
      declare(type, metadata) if blockers.empty?
    end

    # A body that started with the assignment keeps no blank line at its
    # top.
    # @rbs path: String
    def header_gap(path) #: void
      cut = @edits.last or return
      text = @source.text(path)
      before = text.byteslice(0, cut.from).to_s.lines.last.to_s
      return unless before.match?(/\A\s*(class|module)\b/) && text.byteslice(cut.to, 1) == "\n"
      @edits[-1] = Rename::Edit.new(path: cut.path, from: cut.from, to: cut.to + 1, text: cut.text, why: cut.why)
    end

    # @rbs path: String
    def own?(path) #: bool
      @own_sig.any? { File.expand_path(_1, @source.root) == File.expand_path(path, @source.root) }
    end

    # Keeps the nesting each reference sits in, so its new path can be
    # written the way Ruby resolves it there.
    # @rbs path: String
    # @rbs node: Prism::Node
    # @rbs context: RBS::Resolver::context
    def reference(path, node, context) #: void
      @contexts[node] = context
      super
    end

    def destination_free? #: bool
      taken = @env.constant_decls.key?(RBS::TypeName.new(name: name.to_sym, namespace: @to.to_namespace)) ||
        @env.class_decls.key?(RBS::TypeName.new(name: name.to_sym, namespace: @to.to_namespace))
      return true unless taken
      !!refuse("", 0, "#{moved} exists already")
    end

    # The first body that opens the class in a file the checker read, the
    # file named after the class first, which is the one a require or an
    # autoloader loads.
    def destination #: [String, Prism::ClassNode | Prism::ModuleNode]?
      return refuse("", 0, "#{@to} is not a class or a module in the RBS") unless @env.class_decls.key?(@to)
      base = @to.name.to_s.gsub(/([A-Z]+)([A-Z][a-z])/, "\1_\2").gsub(/([a-z\d])([A-Z])/, "\1_\2").downcase
      @read.sort_by { File.basename(_1, ".rb") == base ? 0 : 1 }.each do |path|
        found = nil #: (Prism::ClassNode | Prism::ModuleNode)?
        # @type var find: ^(Prism::Node, RBS::Resolver::context) -> void
        find = ->(node, context) do
          next if found
          if node.is_a?(Prism::ClassNode) || node.is_a?(Prism::ModuleNode)
            inner = defined_name(node.constant_path, context)
            next found = node if inner == @to
            node.body && find.call(node.body, [context, inner || false])
            next
          end
          node.compact_child_nodes.each { find.call(_1, context) }
        end
        find.call(@source.tree(path).value, nil)
        return [path, found] if found
      end
      refuse("", 0, "#{@to} has no body in a file the type checker read")
    end

    # Resolve a trailing Ruby type assertion in the assignment's original
    # lexical context before moving it. Read the tail after the AST node
    # so a literal containing "#:" is not mistaken for an assertion.
    # @rbs path: String
    # @rbs assignment: Prism::ConstantWriteNode
    # @rbs groups: Array[[Prism::Location, String]]
    def inline_annotation(path, assignment, groups) #: [Integer, Integer, String]?
      ending = assignment.location.end_offset
      text = @source.text(path)
      newline = text.index("\n", ending) || text.bytesize
      tail = text.byteslice(ending, newline - ending).to_s
      return unless tail.lstrip.start_with?("#:")
      first = ending + tail.bytesize - tail.lstrip.bytesize
      group = groups.find { |location, _| location.start_offset == first }
      return refuse(path, assignment.location.end_line, "the inline type of #{@old} could not be read") unless group
      body = group.last
      input = body.delete_prefix("#:").strip.force_encoding(assignment.slice.encoding)
      parsed = RBS::Parser.parse_type(input, require_eof: true)
      unless parsed && parsed.location&.source == input && !contextual_type?(parsed)
        return refuse(path, assignment.location.end_line, "the inline type of #{@old} cannot be carried to a different class",
          "use an annotation with explicit type names")
      end

      resolver = RBS::Resolver::TypeNameResolver.build(@env)
      uses = groups.filter_map { |location, body| inline_import(path, location.start_line, body) }
      imports = TypeImports.map(uses, TypeImports.table(@env).compute_children) unless uses.empty?
      resolved = parsed.map_type_name do |type_name, _, _|
        next type_name if type_name.absolute?
        imported = imports&.resolve?(type_name)
        target = resolver.resolve(imported || type_name, context: @contexts[assignment])
        return refuse(path, assignment.location.end_line, "the inline type name #{type_name} has no verified binding for the move",
          "qualify the type name before moving the constant") unless target&.absolute?
        target
      end
      [first, first + body.bytesize, "#: #{resolved}"]
    rescue RBS::ParsingError
      refuse(path, assignment.location.end_line, "the inline type of #{@old} could not be parsed")
    end

    # @rbs type: RBS::Types::t
    def contextual_type?(type) #: bool
      return true if type.is_a?(RBS::Types::Bases::Self) || type.is_a?(RBS::Types::Bases::Instance) ||
        type.is_a?(RBS::Types::Bases::Class) || type.is_a?(RBS::Types::Variable)
      contextual = false
      type.each_type { contextual ||= contextual_type?(_1) }
      contextual
    end

    # The assignment, with its comments, on the lines after the header of
    # the class body, with a `#:` type when that file is rbs-inline's.
    # @rbs body: [String, Prism::ClassNode | Prism::ModuleNode]
    # @rbs moved_text: String
    # @rbs type: String
    # @rbs annotated: bool
    def insert(body, moved_text, type, annotated) #: void
      path, klass = body
      text = @source.text(path)
      header = klass.is_a?(Prism::ClassNode) && klass.superclass ? klass.superclass : klass.constant_path
      stop = text.index("\n", header.location.end_offset) or return refuse(path, klass.location.start_line, "#{@to} has no body on lines of its own")
      rest = text.byteslice(header.location.end_offset, stop - header.location.end_offset).to_s.strip
      return refuse(path, klass.location.start_line, "#{@to}'s header shares its line with other code") unless rest.empty? || rest.start_with?("#")
      line_start = (text.byteslice(0, klass.location.start_offset).to_s.rindex("\n") || -1) + 1
      indent = text.byteslice(line_start, klass.location.start_offset - line_start).to_s[/\A[ \t]*/].to_s + "  "
      lines = moved_text.lines.reject { _1.strip.empty? }
      if lines.any? { _1.include?("\"\"\"") || _1.rstrip.end_with?("\\") }
        return refuse(path, klass.location.start_line, "the assignment does not move as lines")
      end
      out = lines.map { indent + _1.lstrip }
      last = out.last.to_s.chomp
      last += " #: #{type}" if !annotated && text.include?("rbs_inline: enabled")
      out[-1] = last + "\n"
      blank = text.byteslice(stop + 1, 1) == "\n" ? "" : "\n"
      # Class bodies execute while loading. A method body can run later,
      # but a singleton method's receiver runs at definition time.
      @references.each do |file, node|
        next unless file == path && node.location.start_offset < stop + 1
        next if deferred?(file, node)
        @edits.clear
        return refuse(file, node.location.start_line, "this read may run before #{moved} is set",
          "define #{@to} earlier or keep the constant here")
      end
      @edits << Rename::Edit.new(path: path, from: stop + 1, to: stop + 1, text: out.join + blank, why: "def")
    end

    # @rbs path: String
    # @rbs node: Prism::Node
    def deferred?(path, node) #: bool
      offset = node.location.start_offset
      visit = @source.visits_at(path, offset).find { _1.node.equal?(node) } or return false
      visit.scopes.any? do |scope|
        next false unless scope.is_a?(Prism::DefNode)
        receiver = scope.receiver
        !receiver || receiver.location.end_offset <= offset
      end
    end

    # Check the inserted assignment after every Ruby edit. In a move
    # within one file, removing the source can shift the insertion.
    # @rbs path: String
    # @rbs value: Prism::StringNode
    def preserves_literal?(path, value) #: bool
      edits = @edits.select { _1.path == path }
      insertion = edits.find { _1.why == "def" && !_1.text.empty? } or return false
      text = @source.text(path).dup
      start = insertion.from
      edits.sort_by { [-_1.from, -_1.to] }.each do |edit|
        text[edit.from...edit.to] = edit.text.b
        start += edit.text.bytesize - (edit.to - edit.from) if edit.from < insertion.from
      end
      parsed = Prism.parse(text, filepath: path)
      return false unless parsed.success?
      stop = start + insertion.text.bytesize
      write = parsed.value.breadth_first_search do |node|
        node.is_a?(Prism::ConstantWriteNode) && node.name.to_s == name &&
          node.location.start_offset >= start && node.location.end_offset <= stop
      end
      return false unless write.is_a?(Prism::ConstantWriteNode)
      literal = write.value
      literal.is_a?(Prism::StringNode) && Source.same_string?(value, literal)
    end

    # @rbs file: String
    # @rbs node: Prism::Node
    def reference_edit(file, node) #: void
      @edits << Rename::Edit.new(path: file, from: node.location.start_offset, to: node.location.end_offset, text: written(@contexts[node]), why: "reference")
    end

    # The path of the moved constant as written at a reference: the short
    # one when Ruby resolves it there to the class, the absolute one when
    # another constant of that name is nearer.
    # @rbs context: RBS::Resolver::context
    def written(context) #: String
      parts = @to.namespace.path + [@to.name]
      first = @resolver.resolve(parts.first.to_s.to_sym, context: context)&.name
      owner = first
      parts.drop(1).each { owner = owner && @resolver.resolve_child(owner, _1)&.name }
      short = parts.join("::")
      "#{owner == @to ? short : "::#{short}"}::#{name}"
    rescue RBS::BaseError
      "::#{parts&.join('::')}::#{name}"
    end

    # `NAME: Type` on the line after the header of the class's declaration
    # in the project's RBS.
    # @rbs type: String
    # @rbs metadata: String
    def declare(type, metadata) #: void
      entry = @env.class_decls[@to] or return
      decl = entry.each_decl.find { own?(_1.location&.buffer&.name.to_s) }
      location = decl&.location #: untyped
      return refuse("", 0, "#{@to} is declared by a library, which tydy does not change") unless location
      insert_signature(@to, decl, location, "#{metadata}#{name}: #{type}")
    end
  end
end
