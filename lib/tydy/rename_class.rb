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
      before
    end

    # Puts the files back where they were, with their text before.
    # @rbs before: Hash[String, String]
    def put_back(before) #: void
      renames.each { |from, to| File.delete(File.join(@source.root, to)) if File.exist?(File.join(@source.root, to)) && from != to }
      before.each { |file, text| File.binwrite(File.join(@source.root, file), text) }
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
        [path, c.line, c.name, c.kind, read.(c.receiver_type), read.(c.data["return_type"]), c.decls.map { read.(_1) }.sort].to_s
      end
      list += calls.diagnostics.map do |path, d|
        [renamed ? paths.fetch(path, path) : path, d.dig("start", "line"), d["code"], read.(d["message"].to_s)].to_s
      end
      list.tally
    end

    # A checker numbers the type variables it makes, and the numbers go on
    # counting in a second run of the same process.
    # @rbs text: String?
    def fresh(text) #: String?
      text&.gsub(/\b([A-Z][A-Za-z_]*)\(\d+\)/, '(_)')
    end

    # @rbs text: String?
    def renamed(text) #: String?
      full = @old.to_s.delete_prefix("::")
      fresh(text)&.gsub(/(?<![\w:])(::)?#{Regexp.escape(full)}(?!\w)/) { "#{$1}#{full.sub(/\w+\z/, @new)}" }
    end

    def plan #: void
      return refuse("", 0, "#{@new} is not a constant name") unless @new.match?(/\A[A-Z][A-Za-z0-9_]*\z/)
      entry = @env.class_decls[@old] or return refuse("", 0, "#{@old} is not a class or a module in the RBS")
      own = @own_sig.map { File.expand_path(_1, @source.root) }
      entry.each_decl do |decl|
        file = decl.location&.buffer&.name.to_s
        refuse(relative(file), decl.location&.start_line || 0, "#{@old} is declared by a library, which tydy does not change") unless own.include?(File.expand_path(file, @source.root))
      end
      return unless blockers.empty? && free?
      @own_sig.each { signatures_in(relative(_1)) }
      @read.each { ruby(_1) }
      defined
      comments
      unread
      files
    end

    # Every type name in a signature file that resolves to the class.
    # @rbs path: String
    def signatures_in(path) #: void
      _, _, decls = RBS::Parser.parse_signature(File.binread(File.join(@source.root, path)))
      resolver = RBS::Resolver::TypeNameResolver.build(@env)
      decls.each { declaration(path, _1, nil, resolver) }
    rescue RBS::ParsingError
      refuse(path, 0, "the signature file does not parse")
    end

    # @rbs path: String
    # @rbs decl: untyped
    # @rbs context: RBS::Resolver::context
    # @rbs resolver: RBS::Resolver::TypeNameResolver
    def declaration(path, decl, context, resolver) #: void
      case decl
      when RBS::AST::Declarations::Class, RBS::AST::Declarations::Module
        outer = innermost(context)
        full = decl.name.absolute? ? decl.name : RBS::TypeName.new(name: decl.name.name, namespace: outer ? outer.to_namespace + decl.name.namespace : RBS::Namespace.root + decl.name.namespace)
        name_at(path, decl.location&.[](:name)) if full == @old
        if decl.is_a?(RBS::AST::Declarations::Class) && (parent = decl.super_class)
          type_name(path, parent.name, parent.location&.[](:name), context, resolver)
          parent.args.each { type(path, _1, context, resolver) }
        end
        if decl.is_a?(RBS::AST::Declarations::Module)
          decl.self_types.each { type_name(path, _1.name, _1.location&.[](:name), context, resolver) }
        end
        inner = [context, full] #: RBS::Resolver::context
        decl.members.each { declaration(path, _1, inner, resolver) }
      when RBS::AST::Declarations::Interface
        decl.members.each { declaration(path, _1, context, resolver) }
      when RBS::AST::Declarations::TypeAlias, RBS::AST::Declarations::Constant, RBS::AST::Declarations::Global,
           RBS::AST::Members::InstanceVariable, RBS::AST::Members::ClassInstanceVariable, RBS::AST::Members::ClassVariable,
           RBS::AST::Members::AttrReader, RBS::AST::Members::AttrWriter, RBS::AST::Members::AttrAccessor
        type(path, decl.type, context, resolver)
      when RBS::AST::Members::MethodDefinition
        decl.overloads.each { |o| o.method_type.each_type { type(path, _1, context, resolver) } }
      when RBS::AST::Members::Include, RBS::AST::Members::Extend, RBS::AST::Members::Prepend
        type_name(path, decl.name, decl.location&.[](:name), context, resolver)
        decl.args.each { type(path, _1, context, resolver) }
      when RBS::AST::Declarations::ClassAlias, RBS::AST::Declarations::ModuleAlias
        type_name(path, decl.old_name, decl.location&.[](:old_name), context, resolver)
      end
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
      return unless name.name == @old.name
      resolved = resolver.resolve(name, context: context)
      return refuse(path, location&.start_line || 0, "the RBS cannot resolve #{name}") unless resolved
      name_at(path, location) if resolved == @old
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
        next unless text.include?("rbs_inline: enabled")
        offset = 0
        text.each_line do |line|
          if line.match?(/\A\s*#\s*(:|@rbs|\[)/) || line.match?(/#:\s/)
            start = line.index("#").to_i
            line.to_enum(:scan, /(?<![\w:])(?:::)?(?:[A-Z]\w*::)*#{Regexp.escape(name)}\b/).each do
              match = Regexp.last_match or next
              next if match.begin(0).to_i < start
              stop = offset + line[0, match.end(0).to_i].to_s.bytesize
              comment(path, text, stop, match[0].to_s, resolver)
            end
          end
          offset += line.bytesize
        end
      end
    end

    # @rbs path: String
    # @rbs text: String
    # @rbs stop: Integer
    # @rbs written: String
    # @rbs resolver: RBS::Resolver::TypeNameResolver
    def comment(path, text, stop, written, resolver) #: void
      line = text.byteslice(0, stop).to_s.count("\n") + 1
      nesting = nesting_at(path, stop) or return refuse(path, line, "#{written} in an rbs-inline comment sits in a class the RBS does not know", "rename it there by hand")
      context = nesting.first
      resolved = resolver.resolve(RBS::TypeName.parse(written), context: context)
      return refuse(path, line, "the RBS cannot resolve #{written} in an rbs-inline comment", "rename it there by hand") unless resolved
      edit(path, stop - name.bytesize, stop, "comment") if resolved == @old
    end

    # The nesting of the classes and modules around an offset, or nil when
    # one of them is not in the RBS.
    # @rbs path: String
    # @rbs offset: Integer
    def nesting_at(path, offset) #: [RBS::Resolver::context]?
      context = nil #: RBS::Resolver::context
      node = @source.tree(path).value #: Prism::Node?
      while node
        inner = node.compact_child_nodes.find { _1.location.start_offset <= offset && offset < _1.location.end_offset }
        if inner.is_a?(Prism::ClassNode) || inner.is_a?(Prism::ModuleNode)
          owner = defined_name(inner.constant_path, context) or return nil
          context = [context, owner]
        end
        node = inner
      end
      [context]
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
      requires(old_base, new_base)
    end

    # require and require_relative strings that end in the old file name.
    # @rbs old_base: String
    # @rbs new_base: String
    def requires(old_base, new_base) #: void
      @read.each do |path|
        @source.tree(path).value.breadth_first_search do |node|
          if node.is_a?(Prism::CallNode) && node.receiver.nil? && %i[require require_relative].include?(node.name)
            arg = node.arguments&.arguments&.first
            if arg.is_a?(Prism::StringNode) && File.basename(arg.unescaped) == old_base && (loc = arg.content_loc)
              edit_text(path, loc.end_offset - old_base.bytesize, loc.end_offset, new_base, "require")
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
