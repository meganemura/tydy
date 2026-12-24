# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # A constant that holds a value renamed at its assignment, every
  # reference that resolves to it, and its RBS declaration. The calls JSON
  # holds no constants, so each reference is resolved the way Ruby resolves
  # it: through the lexical nesting it is written in, then the ancestors,
  # with the project's RBS as the list of what exists. A reference RBS
  # cannot resolve, a name in a file the checker did not read, and a name
  # passed as a symbol or a string refuse it. A class or a module is
  # refused, because an autoloader finds it by its file's name.
  class Constant
    # Calls that name a constant by a literal and that tydy cannot follow.
    BY_NAME = %i[const_get const_set const_defined? const_source_location remove_const autoload
      autoload?].freeze #: Array[Symbol]
    # Calls that name a constant of their own class body by a literal; the
    # literal is renamed with it.
    OWN = %i[private_constant public_constant deprecate_constant].freeze #: Array[Symbol]

    # @rbs @source: Source
    # @rbs @env: RBS::Environment
    # @rbs @resolver: RBS::Resolver::ConstantResolver
    # @rbs @unknown: bool
    # @rbs @old: RBS::TypeName
    # @rbs @new: String
    # @rbs @own_sig: Array[String]
    # @rbs @read: Array[String]

    attr_reader :edits #: Array[Rename::Edit]
    attr_reader :blockers #: Array[Rename::Blocker]

    # @rbs calls: Calls
    # @rbs source: Source
    # @rbs hierarchy: Hierarchy
    # @rbs old: String
    # @rbs new: String
    def initialize(calls, source, hierarchy, old:, new:) #: void
      @source = source
      @read = calls.ruby_paths
      @env = hierarchy.env
      @resolver = RBS::Resolver::ConstantResolver.new(builder: RBS::DefinitionBuilder.new(env: @env))
      @old = RBS::TypeName.parse(old.start_with?("::") ? old : "::#{old}")
      @new = new
      @own_sig = calls.signature_paths
      @unknown = false
      @edits = []
      @blockers = []
      plan
      @blockers = @blockers.uniq
    end

    def assumptions #: Array[Rename::Assumption]
      []
    end

    def ok? #: bool
      blockers.empty?
    end

    def target #: String
      @old.to_s
    end

    # Writes the edits, and gives back each file's text before them.
    def write #: Hash[String, String]
      before = {} #: Hash[String, String]
      edits.group_by(&:path).each do |file, list|
        full = File.join(@source.root, file)
        text = File.binread(full)
        before[file] = text
        out = text.dup
        # Both the input buffer and Prism offsets are byte-oriented.
        list.sort_by { [-_1.from, -_1.to] }.each { |e| out[e.from...e.to] = e.text.b }
        File.binwrite(full, out)
      end
      before
    end

    private

    # @rbs path: String
    # @rbs line: Integer
    # @rbs body: String
    def inline_import(path, line, body) #: RBS::AST::Directives::Use?
      source = TypeImports.inline_source(body) or return
      directive = TypeImports.parse_inline(source)
      return directive if directive

      refuse(path, line, "an rbs-inline use annotation could not be read", "put each use directive on its own annotation")
      nil
    rescue RBS::ParsingError
      refuse(path, line, "an rbs-inline use annotation could not be read", "fix the use annotation first")
      nil
    end

    def name #: String
      @old.name.to_s
    end

    def plan #: void
      return refuse("", 0, "#{@new} is not a constant name") unless @new.match?(/\A[A-Z][A-Za-z0-9_]*\z/)
      if @env.class_decls.key?(@old)
        return refuse("", 0, "#{@old} is a class or a module, which an autoloader finds by its file's name", "run tydy class")
      end
      entry = @env.constant_decls.fetch(@old, nil)
      return refuse("", 0, "#{@old} has no constant declaration in the RBS", "declare it, with `#:` after the assignment in rbs-inline") unless entry
      return unless free?
      signature(entry)
      @read.each { ruby(_1) }
      defined
      unread
    end

    # The RBS also describes constants of libraries, such as stubs of what
    # the project calls. Those are set outside the project, where tydy does
    # not write.
    def defined #: void
      return if @edits.any? { _1.why == "def" }
      refuse("", 0, "#{@old} is not set in the project's Ruby, so its RBS describes a library", "rename it in the library")
    end

    # The new name must name nothing the project or its libraries declare,
    # so no reference can resolve to another constant after the rename.
    def free? #: bool
      taken = @env.constant_decls.keys.any? { _1.name.to_s == @new } || @env.class_decls.keys.any? { _1.name.to_s == @new }
      taken ||= @read.any? { @source.text(_1).match?(/\b#{Regexp.escape(@new)}\b/) }
      return true unless taken
      !!refuse("", 0, "#{@new} is a constant already", "choose another name")
    end

    # Byte positions of the first owned comment or annotation, the
    # declaration itself, and its exclusive end in an environment file.
    # @rbs path: String
    # @rbs decl: RBS::AST::Declarations::Class | RBS::AST::Declarations::Module | RBS::AST::Declarations::Constant | RBS::AST::Ruby::Declarations::Base
    # @rbs location: RBS::Location
    def signature_span(path, decl, location) #: [Integer, Integer, Integer]?
      text = @source.text(path)
      at = @source.offset(path, location.start_line, location.start_column)
      from = at
      # Only cut metadata attached to this declaration by the RBS parser.
      # A move needs the original spelling and order, including delimiters.
      parts = case decl
              when RBS::AST::Declarations::Class, RBS::AST::Declarations::Module, RBS::AST::Declarations::Constant
                [decl.comment, *decl.annotations].compact
              when RBS::AST::Ruby::Declarations::ConstantDecl
                [decl.comment].compact
              else
                [] #: Array[RBS::AST::Comment | RBS::AST::Annotation]
              end
      parts.reverse_each do |part|
        loc = part.location
        last = loc && @source.offset(path, loc.end_line, loc.end_column)
        unless loc && last && last <= from && text.byteslice(last, from - last).to_s.strip.empty?
          @edits.clear
          return refuse(path, location.start_line, "the RBS metadata for #{@old} has no separate, contiguous range",
            "place its comment and annotations directly above the declaration")
        end
        from = @source.offset(path, loc.start_line, loc.start_column)
      end
      to = @source.offset(path, location.end_line, location.end_column)
      [from, at, to]
    end

    # The header can span several lines. An annotation following the
    # header on the same line belongs to the next member.
    # @rbs owner: RBS::TypeName
    # @rbs decl: RBS::AST::Declarations::Class | RBS::AST::Declarations::Module | RBS::AST::Ruby::Declarations::Base | nil
    # @rbs location: RBS::Location
    # @rbs content: String
    def insert_signature(owner, decl, location, content) #: bool
      path = relative(location.buffer.name.to_s)
      text = @source.text(path)
      last = case decl
             when RBS::AST::Declarations::Class then decl.super_class&.location
             when RBS::AST::Declarations::Module then location[:self_types]
             end
      header = last || location[:type_params] || location[:name] or
        return !!refuse(path, location.start_line, "the declaration of #{owner} has no name in its text")
      finish = @source.offset(path, header.end_line, header.end_column)
      stop = text.index("\n", finish) or return !!refuse(path, location.start_line, "the declaration of #{owner} has no body")
      tail = text.byteslice(finish, stop - finish).to_s.strip
      unless tail.empty? || tail.start_with?("#")
        @edits.clear
        return !!refuse(path, header.end_line, "the RBS header of #{owner} shares its line with other code",
          "put the body and its annotations on separate lines after the header")
      end
      line_start = @source.offset(path, location.start_line, 0)
      start = @source.offset(path, location.start_line, location.start_column)
      indent = text.byteslice(line_start, start - line_start).to_s[/\A[ \t]*/].to_s + "  "
      @edits << Rename::Edit.new(path: path, from: stop + 1, to: stop + 1, text: "#{indent}#{content}\n", why: "signature")
      true
    end

    # @rbs entry: untyped
    def signature(entry) #: void
      decl = entry.decl
      location = decl.location or return refuse("", 0, "the declaration of #{@old} has no place in a file")
      path = relative(location.buffer.name.to_s)
      unless @own_sig.any? { File.expand_path(_1, @source.root) == File.expand_path(path, @source.root) }
        return refuse(path, location.start_line, "#{@old} is declared by a library, which tydy does not change")
      end
      start = location.start_pos
      text = File.binread(File.join(@source.root, path))
      found = text.byteslice(start, text.bytesize - start).to_s.index(/#{Regexp.escape(name)}\s*:/) or return refuse(path, location.start_line, "the declaration does not start with its name")
      from = start + found
      edit(path, from, from + name.bytesize, "signature")
    end

    # @rbs path: String
    def ruby(path) #: void
      walk(path, @source.tree(path).value, nil)
    end

    # @rbs path: String
    # @rbs node: Prism::Node
    # @rbs context: RBS::Resolver::context
    def walk(path, node, context) #: void
      case node
      when Prism::ClassNode, Prism::ModuleNode
        walk(path, node.superclass, context) if node.is_a?(Prism::ClassNode) && node.superclass
        walk(path, node.constant_path, context)
        inner = @unknown ? nil : defined_name(node.constant_path, context)
        unless inner
          return unless mentions?(node)
          return refuse(path, node.location.start_line, "the class #{node.constant_path.slice} is not in the RBS, so its constants cannot be resolved") unless see_through?(node, context)
          @unknown = true
          begin
            node.body && walk(path, node.body, context)
          ensure
            @unknown = false
          end
          return
        end
        node.body && walk(path, node.body, [context, inner])
        return
      when Prism::ConstantReadNode, Prism::ConstantPathNode, Prism::ConstantWriteNode, Prism::ConstantOperatorWriteNode,
           Prism::ConstantOrWriteNode, Prism::ConstantAndWriteNode, Prism::ConstantTargetNode, Prism::ConstantPathTargetNode
        reference(path, node, context)
        return if node.is_a?(Prism::ConstantReadNode) || node.is_a?(Prism::ConstantTargetNode)
      when Prism::CallNode
        if OWN.include?(node.name) || BY_NAME.include?(node.name)
          literal_names(path, node, context)
          named = ->(n) { (n.is_a?(Prism::SymbolNode) || n.is_a?(Prism::StringNode)) && names?(n.unescaped) }
          [node.receiver, node.block, *(node.arguments&.arguments || []).reject(&named)].compact.each { walk(path, _1, context) }
          return
        end
      when Prism::SymbolNode, Prism::StringNode
        if names?(node.unescaped)
          refuse(path, node.location.start_line, "#{node.slice} names #{name} by a literal", "pass the constant itself, or rename it by hand")
        end
      end
      node.compact_child_nodes.each { walk(path, _1, context) }
    end

    # private_constant :NAME in the class that owns NAME is renamed with it;
    # const_get(:NAME) and the like refuse it.
    # @rbs path: String
    # @rbs call: Prism::CallNode
    # @rbs context: RBS::Resolver::context
    def literal_names(path, call, context) #: void
      return unless OWN.include?(call.name) || BY_NAME.include?(call.name)
      (call.arguments&.arguments || []).each do |arg|
        next unless (arg.is_a?(Prism::SymbolNode) || arg.is_a?(Prism::StringNode)) && names?(arg.unescaped)
        owner = innermost(context)
        if arg.unescaped == name && OWN.include?(call.name) && call.receiver.nil? && owner && RBS::TypeName.new(name: name.to_sym, namespace: owner.to_namespace) == @old
          loc = arg.is_a?(Prism::SymbolNode) ? arg.value_loc : arg.content_loc
          next unless loc
          edit(path, loc.start_offset, loc.end_offset, "literal")
        else
          refuse(path, arg.location.start_line, "#{call.name}(#{arg.slice}) names #{name} by a literal", "rename it by hand")
        end
      end
    end

    # Whether a literal is the constant's name or a path that holds it, as
    # "Shop::RATE", which const_get and many libraries take.
    # @rbs text: String
    def names?(text) #: bool
      return true if text == name
      text.include?(name) && text.valid_encoding? && text.match?(/\A(::)?([A-Z]\w*::)*#{Regexp.escape(name)}(::[A-Z]\w*)*\z/)
    end

    # @rbs path: String
    # @rbs node: Prism::Node
    # @rbs context: RBS::Resolver::context
    def reference(path, node, context) #: void
      written, loc, = parts(node)
      return unless written == name && loc
      resolved = resolve(node, context)
      if resolved.nil?
        if node.is_a?(Prism::ConstantWriteNode) && context.nil? && @old.namespace.empty?
          resolved = @old
        elsif node.is_a?(Prism::ConstantWriteNode) && context
          owner = innermost(context) or return refuse(path, node.location.start_line, "#{node.slice} is set in a class the RBS does not know")
          resolved = RBS::TypeName.new(name: name.to_sym, namespace: owner.to_namespace)
        else
          return refuse(path, node.location.start_line, "the RBS cannot resolve #{node.slice}", "declare what it names in the RBS")
        end
      end
      edit(path, loc.start_offset, loc.end_offset, node.is_a?(Prism::ConstantWriteNode) ? "def" : "reference") if resolved == @old
    end

    # The name a node writes, where that name sits, and the path before it.
    # @rbs node: Prism::Node
    def parts(node) #: [String?, Prism::Location?, Prism::Node?]
      case node
      when Prism::ConstantReadNode, Prism::ConstantTargetNode
        [node.name.to_s, node.location, nil]
      when Prism::ConstantWriteNode, Prism::ConstantOperatorWriteNode, Prism::ConstantOrWriteNode, Prism::ConstantAndWriteNode
        [node.name.to_s, node.name_loc, nil]
      when Prism::ConstantPathNode, Prism::ConstantPathTargetNode
        [node.name.to_s, node.name_loc, node.parent]
      else
        [nil, nil, nil]
      end
    end

    # What a reference names, the way Ruby looks it up from where it is.
    # @rbs node: Prism::Node
    # @rbs context: RBS::Resolver::context
    def resolve(node, context) #: RBS::TypeName?
      case node
      when Prism::ConstantReadNode, Prism::ConstantTargetNode, Prism::ConstantWriteNode, Prism::ConstantOperatorWriteNode,
           Prism::ConstantOrWriteNode, Prism::ConstantAndWriteNode
        return unless node.is_a?(Prism::ConstantReadNode) || node.is_a?(Prism::ConstantTargetNode)
        @resolver.resolve(node.name, context: context)&.name
      when Prism::ConstantPathNode, Prism::ConstantPathTargetNode
        parent = node.parent
        owner = parent ? resolve(parent, context) : RBS::TypeName.parse("::Object")
        return unless owner && node.name
        return RBS::TypeName.new(name: node.name, namespace: RBS::Namespace.root) if parent.nil?
        @resolver.resolve_child(owner, node.name)&.name
      end
    rescue RBS::BaseError
      nil
    end

    # The class a class or module body defines, as RBS names it.
    # @rbs path_node: Prism::Node
    # @rbs context: RBS::Resolver::context
    def defined_name(path_node, context) #: RBS::TypeName?
      case path_node
      when Prism::ConstantReadNode
        # A bare class or module definition binds in the current namespace.
        # Looking it up as a read could pick a namesake in an outer scope.
        outer = innermost(context)
        return if context && !outer
        candidate = RBS::TypeName.new(name: path_node.name, namespace: outer ? outer.to_namespace : RBS::Namespace.root)
        @env.normalize_module_name?(candidate) || nil
      else
        resolve(path_node, context)
      end
    end

    # The class body a context is in, or nil at the top or in one RBS does
    # not know.
    # @rbs context: RBS::Resolver::context
    def innermost(context) #: RBS::TypeName?
      return unless context
      last = context.last
      last.is_a?(RBS::TypeName) ? last : nil
    end

    # @rbs node: Prism::Node
    # A class the RBS does not know, such as a test, adds to the nesting
    # only what it defines and what it inherits or includes. When none of
    # those has the name, the name resolves inside it as it does outside, so
    # its body is read in the outer nesting. A class or module inside it is
    # not known either, and refuses.
    # @rbs node: Prism::ClassNode | Prism::ModuleNode
    # @rbs context: RBS::Resolver::context
    def see_through?(node, context) #: bool
      parents = [] #: Array[Prism::Node]
      parents << node.superclass if node.is_a?(Prism::ClassNode) && node.superclass
      found = node.body&.breadth_first_search do |inner|
        case inner
        when Prism::ConstantWriteNode, Prism::ConstantOrWriteNode, Prism::ConstantAndWriteNode, Prism::ConstantOperatorWriteNode
          inner.name.to_s == name
        when Prism::ClassNode, Prism::ModuleNode
          inner.constant_path.slice.split("::").last == name
        when Prism::CallNode
          if inner.receiver.nil? && %i[include extend prepend].include?(inner.name)
            args = inner.arguments&.arguments || []
            next true unless args.all? { _1.is_a?(Prism::ConstantReadNode) || _1.is_a?(Prism::ConstantPathNode) }
            parents.concat(args)
          end
          false
        else
          false
        end
      end
      return false if found
      parents.all? do |parent|
        owner = resolve(parent, context)
        owner && !@resolver.children(owner).key?(name.to_sym)
      rescue RBS::BaseError
        false
      end
    end

    # @rbs node: Prism::Node
    def mentions?(node) #: bool
      node.slice.match?(/\b#{Regexp.escape(name)}\b/)
    end

    # Files the checker did not read cannot be resolved; the name in one
    # refuses the rename.
    def unread #: void
      unread_text(@source.ruby_paths - @read + @source.template_paths)
    end

    # @rbs paths: Array[String]
    def unread_text(paths) #: void
      paths.each do |file|
        full = File.join(@source.root, file)
        next unless File.file?(full) && File.size(full) < 2_000_000
        text = File.binread(full)
        next unless text.valid_encoding? || text.force_encoding(Encoding::UTF_8).valid_encoding?
        index = text.index(/\b#{Regexp.escape(name)}\b/) or next
        refuse(file, text.byteslice(0, index).to_s.count("\n") + 1, "#{name} in a file the type checker did not read", "rename it there by hand, or check the file")
      end
    end

    # @rbs path: String
    def relative(path) #: String
      full = File.expand_path(path, @source.root)
      root = File.expand_path(@source.root) + "/"
      full.start_with?(root) ? full.delete_prefix(root) : path
    end

    # @rbs path: String
    # @rbs from: Integer
    # @rbs to: Integer
    # @rbs why: String
    def edit(path, from, to, why) #: void
      edit = Rename::Edit.new(path: path, from: from, to: to, text: @new, why: why)
      @edits << edit unless @edits.include?(edit)
    end

    # @rbs path: String
    # @rbs line: Integer
    # @rbs reason: String
    # @rbs fix: String?
    def refuse(path, line, reason, fix = nil) #: nil
      @blockers << Rename::Blocker.new(path: path, line: line, reason: reason, fix: fix)
      nil
    end
  end
end
