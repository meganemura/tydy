# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # A class or a module put into a namespace below its own, as
  # `Shop::Tax` into `Shop::Pricing::Tax`. `class Tax` becomes
  # `class Pricing::Tax` where it stands, and is not wrapped in
  # `module Pricing`: the nesting of its body then holds the same scopes as
  # before, so no constant in the body can resolve to another one. Each
  # reference takes the new part in front of the class's own name. The plan
  # of a rename finds the places; the file moves with `move-file` before.
  class NestClass < RenameClass
    # Comments that Ruby or rbs-inline reads only ahead of all code.
    MAGIC = /\A\s*#(!|.*\b(frozen[_-]string[_-]literal|rbs_inline|(en)?coding|warn[_-]indent|warn[_-]past[_-]scope|shareable[_-]constant[_-]value|typed)\s*[:=])/i #: Regexp

    # @rbs @full: RBS::TypeName
    # @rbs @names: Array[String]
    # @rbs @others: Array[RBS::TypeName]
    # @rbs @unsure: bool
    # @rbs @exists: bool
    # @rbs @openings: Array[[String, Prism::Node]]
    # @rbs @added: Hash[String, Array[Integer]]

    # @rbs calls: Calls
    # @rbs source: Source
    # @rbs hierarchy: Hierarchy
    # @rbs old: String
    # @rbs new: String
    def initialize(calls, source, hierarchy, old:, new:) #: void
      @full = RBS::TypeName.parse("::#{new.delete_prefix("::")}")
      outer = old.delete_prefix("::").split("::")[0...-1] || []
      path = new.delete_prefix("::").split("::")
      below = path.first(outer.size) == outer && path.size > outer.size + 1
      # The namespaces between the old one and the class, outermost first.
      @names = below ? path[outer.size...-1].to_a : [] #: Array[String]
      @others = []
      @unsure = false
      @exists = false
      @openings = []
      @added = {}
      super(calls, source, hierarchy, old: old, new: [*@names, path.last].join("::"))
    end

    # Steep hints that a body lacks the methods that another body of the
    # module holds. The lines that open a namespace first are such bodies.
    # @rbs before: Calls
    # @rbs after: Calls
    def differences(before, after) #: Array[[String, Integer, Integer]]
      openers = edits.select { _1.why == "namespace" }.flat_map do |e|
        first = @source.text(e.path).byteslice(0, e.from).to_s.count("\n") + 1
        (first..first + e.text.count("\n")).map { [e.path, _1] }
      end
      super.reject do |key, was, now|
        now > was && key.include?("MethodDefinitionMissing") && openers.any? { |path, line| key.start_with?("[#{path.inspect}, #{line}, ") }
      end
    end

    private

    def rename_destination #: RBS::TypeName?
      @full
    end

    def valid_name? #: bool
      if @names.empty? || @full.name != @old.name
        return !!refuse("", 0, "#{@full} is not #{name} in a namespace below #{@old.namespace.empty? ? "the top level" : @old.namespace.to_s.delete_suffix("::")}",
          "keep the last name, and rename the class in a run of its own")
      end
      return true if @names.all?(/\A[A-Z][A-Za-z0-9_]*\z/)
      !!refuse("", 0, "#{@new} is not a constant name")
    end

    def plan #: void
      super
      return unless blockers.empty?
      declare
      open
    end

    # The namespaces that the class goes into.
    def scopes #: Array[RBS::TypeName]
      @names.each_index.map do |i|
        RBS::TypeName.new(namespace: RBS::Namespace.new(path: @old.namespace.path + @names.first(i).map(&:to_sym), absolute: true), name: @names.fetch(i).to_sym)
      end
    end

    # A new namespace must have a name that nothing else has, so no
    # reference changes what it reaches. One that exists must be a module,
    # because the class may load first and a class cannot be opened without
    # its superclass.
    def free? #: bool
      scopes.each do |scope|
        case @env.class_decls[scope]
        when nil
          next unless @env.class_alias_decls.key?(scope) || @env.constant_decls.key?(scope)
          return !!refuse("", 0, "#{scope} is not a module", "choose another namespace")
        when RBS::Environment::ModuleEntry then next
        else return !!refuse("", 0, "#{scope} is a class, which may not be loaded when #{name} is", "choose a module as the namespace")
        end
      end
      if @env.class_decls.key?(@full) || @env.constant_decls.key?(@full) || @env.class_alias_decls.key?(@full)
        return !!refuse("", 0, "#{@full} is a constant already", "choose another namespace")
      end
      first = scopes.fetch(0)
      @exists = @env.class_decls.key?(first)
      @others = [*@env.class_decls.keys, *@env.constant_decls.keys, *@env.class_alias_decls.keys].select { _1.name == first.name && _1 != first }
      @unsure = unknown?(first)
      return true if @exists || (!@unsure && @others.all? { deeper?(_1.namespace) } && !hides?(first))
      !!refuse("", 0, "#{first.name} is a constant already", "choose another namespace")
    end

    # Whether a scope is nested in the one the class is in now.
    # @rbs scope: RBS::Namespace
    def deeper?(scope) #: bool
      outer = @old.namespace.path
      scope.path.size > outer.size && scope.path.first(outer.size) == outer
    end

    # Whether the project's Ruby defines a constant with the last name of a
    # namespace where the RBS does not know it.
    # @rbs scope: RBS::TypeName
    def unknown?(scope) #: bool
      naming(scope) do |path, v|
        node = v.node
        case node
        when Prism::ClassNode, Prism::ModuleNode
          next false unless node.constant_path.slice.split("::").last == scope.name.to_s
          opens(path, node).nil?
        when Prism::ConstantWriteNode, Prism::ConstantOrWriteNode, Prism::ConstantAndWriteNode
          next false unless node.name == scope.name
          nesting = nesting_at(path, node.location.start_offset)
          next true unless nesting
          owner = innermost(nesting.first)&.to_namespace || RBS::Namespace.root
          !@env.constant_decls.key?(RBS::TypeName.new(namespace: owner, name: scope.name))
        when Prism::ConstantTargetNode, Prism::ConstantPathTargetNode, Prism::ConstantPathWriteNode then node.slice.include?(scope.name.to_s)
        else false
        end
      end
    end

    # Whether a new namespace may come before what a reference reaches now.
    # Ruby looks through the bodies around a name first, so a constant of a
    # body inside the old namespace still wins, and an inherited one does not.
    # @rbs scope: RBS::TypeName
    def hides?(scope) #: bool
      naming(scope) do |path, v|
        node = v.node
        next false unless (node.is_a?(Prism::ConstantReadNode) || node.is_a?(Prism::ConstantPathNode)) && node.name == scope.name
        next true unless @read.include?(path)
        context = nesting_at(path, node.location.start_offset) or next true
        found = resolve(node, context.first) or next true
        if node.is_a?(Prism::ConstantPathNode)
          parent = node.parent
          next !parent.nil? && resolve(parent, context.first)&.to_namespace != found.namespace
        end
        !deeper?(found.namespace) || !bodies(context.first).include?(found.namespace)
      end
    end

    # @rbs scope: RBS::TypeName
    # @rbs &block: (String, Source::Visit) -> bool
    def naming(scope, &block) #: bool
      @source.ruby_paths.any? do |path|
        next false unless @source.text(path).b.match?(/\b#{Regexp.escape(scope.name.to_s)}\b/n)
        found = false
        @source.each_visit(path) { |v| found ||= block.call(path, v) }
        found
      end
    end

    # The class and module bodies around a place, innermost first.
    # @rbs context: RBS::Resolver::context
    def bodies(context) #: Array[RBS::Namespace]
      list = [] #: Array[RBS::Namespace]
      while context
        list << (innermost(context)&.to_namespace || RBS::Namespace.root)
        context = context.first
      end
      list
    end

    # Whether a bare name of the namespace reaches it at a place.
    # @rbs path: String
    # @rbs offset: Integer
    def bare?(path, offset) #: bool
      return true if @others.empty? && !@unsure
      return false if @unsure || path.end_with?(".rbs")
      nesting = nesting_at(path, offset) or return false
      scope = bodies(nesting.first).find { |body| body == @old.namespace || @others.any? { _1.namespace == body } }
      scope == @old.namespace
    end

    # @rbs path: String
    # @rbs node: Prism::Node
    # @rbs context: RBS::Resolver::context
    def walk(path, node, context) #: void
      if (node.is_a?(Prism::ClassNode) || node.is_a?(Prism::ModuleNode)) && !@unknown && defined_name(node.constant_path, context) == @old
        @openings << [path, node]
      elsif node.is_a?(Prism::ConstantWriteNode) && node.name == @old.name && !@unknown
        owner = innermost(context)
        @openings << [path, node] if (owner ? owner.to_namespace : RBS::Namespace.root) == @old.namespace
      end
      super
    end

    # @rbs path: String
    # @rbs node: Prism::Node
    # @rbs context: RBS::Resolver::context
    def reference(path, node, context) #: void
      written, loc, parent = parts(node)
      if written == name && loc && @exists
        resolved = resolve(node, context)
        if parent.nil? && resolved && resolved != @old && !node.slice.start_with?("::")
          return refuse(path, node.location.start_line, "#{name} is #{resolved} here, and #{@full} may come before it",
            "write ::#{resolved.to_s.delete_prefix("::")} here first")
        end
        if (@unsure || @others.any?) && parent && resolved == @old && resolve(parent, context)&.to_namespace != @old.namespace
          return refuse(path, node.location.start_line, "#{node.slice} reaches #{@old} through a subclass", "write #{@old} here first")
        end
      end
      super
    end

    # @rbs path: String
    # @rbs name: RBS::TypeName
    # @rbs location: untyped
    # @rbs context: RBS::Resolver::context
    # @rbs resolver: RBS::Resolver::TypeNameResolver
    def type_name(path, name, location, context, resolver) #: void
      if @exists && (name.namespace.path + [name.name]).first == @old.name && !name.absolute?
        resolved = resolver.resolve(name, context: context)
        if resolved && resolved.split.first(@old.split.size) != @old.split
          return refuse(path, location&.start_line || 0, "#{name} is #{resolved} here, and #{@full} may come before it", "write #{resolved} here first")
        end
      end
      super
    end

    # private_constant and the like name a constant of the class around them,
    # which the class leaves.
    # @rbs path: String
    # @rbs call: Prism::CallNode
    # @rbs context: RBS::Resolver::context
    def literal_names(path, call, context) #: void
      found = call.arguments&.arguments.to_a.any? { |arg| (arg.is_a?(Prism::SymbolNode) || arg.is_a?(Prism::StringNode)) && names?(arg.unescaped) }
      refuse(path, call.location.start_line, "#{call.name} names #{name} by a literal", "remove it first") if found
    end

    # A written path in front of the class's name stays, since the new
    # namespace is a constant of what that path names. A bare name may find
    # another constant with the namespace's name first, so it is written in
    # full where there is one.
    # @rbs path: String
    # @rbs from: Integer
    # @rbs to: Integer
    # @rbs why: String
    def edit(path, from, to, why) #: void
      return super if why == "def" || @source.text(path).byteslice(0, from).to_s.end_with?("::") || bare?(path, from)
      return super if @openings.any? { |file, node| file == path && (node.is_a?(Prism::ClassNode) || node.is_a?(Prism::ModuleNode)) && node.constant_path.location.end_offset == to }
      edit = Rename::Edit.new(path: path, from: from, to: to, text: @full.to_s, why: why)
      @edits << edit unless @edits.include?(edit)
    end

    # An autoloader finds the class by the folder of its file too.
    def files #: void
      folder = @names.map { underscore(_1) }.join("/")
      @openings.map(&:first).uniq.each do |path|
        next unless File.basename(path, ".*") == underscore(name)
        dir = File.dirname(path)
        unless dir == folder || dir.end_with?("/#{folder}")
          to = dir == "." ? folder : "#{dir}/#{folder}"
          next refuse(path, 1, "#{path} is named after #{name}, and an autoloader finds #{@full} in #{to}", "run tydy move-file #{path} #{to} --write first")
        end
        left = File.join(dir.delete_suffix(folder), underscore(name)).delete_prefix("/")
        inner = @source.ruby_paths.find { _1.start_with?("#{left}/") } or next
        refuse(inner, 1, "#{left} holds the files of what is nested in #{@old}", "move them to #{dir}/#{underscore(name)} with tydy move-file first")
      end
    end

    # The RBS declares each new namespace once, above the class.
    def declare #: void
      missing = scopes.reject { @env.class_decls.key?(_1) }
      return if missing.empty?
      decl = @env.class_decls.fetch(@old).each_decl.first
      location = decl&.location or return refuse("", 0, "the declaration of #{@old} has no place in a file")
      path = relative(location.buffer.name.to_s)
      from, = signature_span(path, decl, location)
      return unless from
      text = @source.text(path)
      written = location[:name]&.source.to_s.delete_suffix(name)
      start = (text.byteslice(0, from).to_s.rindex("\n") || -1) + 1
      indent = text.byteslice(start, from - start).to_s
      return refuse(path, location.start_line, "the declaration of #{@old} shares its line with other code", "put it on a line of its own") unless indent.strip.empty?
      lines = missing.map { "#{indent}module #{written}#{below(_1)}\n#{indent}end\n\n" }.join
      add(path, start, lines, "signature")
    end

    # Each file that opens the class makes sure of the namespace first,
    # since any of them may load before the others.
    def open #: void
      @openings.group_by(&:first).each do |path, list|
        node = list.map(&:last).min_by { _1.location.start_offset } or next
        missing = scopes.reject { opened?(path, _1, node.location.start_offset) }
        next if missing.empty?
        written = node.is_a?(Prism::ClassNode) || node.is_a?(Prism::ModuleNode) ? node.constant_path.slice.delete_suffix(name) : ""
        openers = missing.map { "module #{written}#{below(_1)}; end" }
        text = @source.text(path)
        from = node.location.start_offset
        start = (text.byteslice(0, from).to_s.rindex("\n") || -1) + 1
        indent = text.byteslice(start, from - start).to_s
        next add(path, from, "#{openers.join("; ")}; ", "namespace") unless indent.strip.empty?
        while start.positive?
          above = (text.byteslice(0, start - 1).to_s.rindex("\n") || -1) + 1
          line = text.byteslice(above, start - above).to_s
          break if !line.strip.start_with?("#") || line.match?(MAGIC)
          start = above
        end
        add(path, start, openers.map { "#{indent}#{_1}\n" }.join + "\n", "namespace")
      end
    end

    # Whether the file opens a namespace at the level of a class body, so it
    # has run, before an offset.
    # @rbs path: String
    # @rbs scope: RBS::TypeName
    # @rbs before: Integer
    def opened?(path, scope, before) #: bool
      found = false
      look = lambda do |node|
        case node
        when Prism::ProgramNode, Prism::StatementsNode
          node.compact_child_nodes.each { look.(_1) }
        when Prism::ClassNode, Prism::ModuleNode
          next if node.location.start_offset >= before
          found ||= opens(path, node) == scope
          node.body && look.(node.body)
        end
      end #: ^(Prism::Node) -> void
      look.(@source.tree(path).value)
      found
    end

    # The class or module that a body opens, or nil where the RBS does not
    # know it.
    # @rbs path: String
    # @rbs node: Prism::ClassNode | Prism::ModuleNode
    def opens(path, node) #: RBS::TypeName?
      innermost(nesting_at(path, node.location.start_offset)&.first)
    end

    # A namespace as written below the class's old one.
    # @rbs scope: RBS::TypeName
    def below(scope) #: String
      scope.split.drop(@old.namespace.path.size).join("::")
    end

    # @rbs path: String
    # @rbs at: Integer
    # @rbs text: String
    # @rbs why: String
    def add(path, at, text, why) #: void
      line = @source.text(path).byteslice(0, at).to_s.count("\n") + 1
      (@added[path] ||= []).concat([line] * text.count("\n"))
      edit_text(path, at, at, text, why)
    end

    # @rbs path: String
    # @rbs line: Integer?
    def line_after(path, line) #: Integer?
      line && line + @added.fetch(path, []).count { _1 <= line }
    end
  end
end
