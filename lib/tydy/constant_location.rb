# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # A literal location query on an absolute class path (`::Owner` or `::A::B`)
  # can use an unchanged declaration's location: the receiver's own
  # declaration, or with inherited lookup its superclass chain's. Lexical
  # receivers (`B.const_source_location`) and relative paths stay guarded so
  # outer-namespace shadowing cannot misidentify the receiver.
  class ConstantLocation
    MUTATIONS = (InlineCall::LOOKUP + %i[const_set remove_const autoload load send __send__ public_send
      delegate delegate_missing_to def_delegator def_delegators]).freeze #: Array[Symbol]
    PROTOCOL = %i[const_source_location const_missing const_added method_missing respond_to_missing?].freeze #: Array[Symbol]
    # `prepend` is already a lookup mutation. CRuby 3.3 lets a module
    # prepended to the superclass win `const_get` while
    # `const_source_location` reports the superclass's own line, so an
    # ancestor that is not a class is not modelled at all.
    MIXINS = %i[include append_features prepend_features].freeze #: Array[Symbol]

    # @rbs query: Prism::CallNode
    def self.direct_query(query) #: [Array[Symbol], Symbol, bool]?
      return unless query.name == :const_source_location && !query.block && !query.safe_navigation?
      owner = absolute_path(query.receiver)
      return unless owner
      args = query.arguments&.arguments
      return unless args && [1, 2].include?(args.size)
      name, inherit = args
      return unless name.is_a?(Prism::SymbolNode) && name.unescaped.valid_encoding? && /\A[A-Z][a-zA-Z0-9_]*\z/.match?(name.unescaped)
      return unless inherit.nil? || inherit.is_a?(Prism::FalseNode) || inherit.is_a?(Prism::TrueNode)

      [owner, name.unescaped.to_sym, !inherit.is_a?(Prism::FalseNode)]
    end

    # @rbs node: Prism::Node?
    def self.absolute_path(node) #: Array[Symbol]?
      return unless node.is_a?(Prism::ConstantPathNode) && (segment = node.name)
      parent = node.parent
      return [segment] unless parent

      prefix = absolute_path(parent)
      prefix && (prefix + [segment])
    end

    # @rbs @root: String
    # @rbs @roots: Hash[String, Prism::ProgramNode]
    # @rbs @complete: bool

    # @rbs source: Source
    # @rbs edited_path: String
    # @rbs candidate: Prism::ProgramNode?
    def initialize(source, edited_path, candidate: nil) #: void
      @root = source.root
      trees = source.ruby_paths_with(edited_path).to_h { [_1, source.tree(_1)] }
      @complete = trees.values.all?(&:success?)
      @roots = trees.transform_values(&:value)
      @roots[edited_path] = candidate if candidate
    end

    # @rbs key: [Array[Symbol], Symbol, bool]
    def declaration(key) #: [String, Prism::Location]?
      return unless @complete

      owner, name, inherit = key
      classes = [] #: Array[[String, Prism::ClassNode, Array[Symbol], Array[Symbol]]]
      openings = Set.new #: Set[Integer]
      @roots.each do |path, root|
        collect_classes(path, root.statements, [], classes, openings)
      end
      if inherit
        resolved = resolve_inherited(classes, owner, name)
        return unless resolved
        selected, mixin_targets = resolved
        owners = mixin_targets.dup
      else
        selected = owner
        mixin_targets = Set.new #: Set[Array[Symbol]]
        owners = Set[owner]
      end
      direct = Set.new #: Set[Integer]
      declarations = [] #: Array[[String, Prism::Location]]
      classes.each do |path, node, class_path, _|
        body = node.body
        next unless body.is_a?(Prism::StatementsNode)
        body.body.each do |statement|
          next unless statement.is_a?(Prism::ConstantWriteNode) && statement.name == name
          owners.add(class_path)
          direct.add(statement.object_id)
          declarations << [path, statement.name_loc] if class_path == selected
        end
      end
      return unless declarations.one?

      owner_names = owners.each_with_object(Set.new) do |segments, acc|
        segments.each { acc.add(_1) }
      end
      return if @roots.values.any? do |root|
        root.breadth_first_search { uncertain?(_1, name, owner_names, openings, direct) }
      end
      return if inherit && @roots.values.any? { mixed?(_1, mixin_targets) }

      declarations.first
    end

    # When a module is prepended to the defining ancestor and both declare the
    # constant, CRuby's `const_get` selects the prepended module while
    # `const_source_location` selects the ancestor. Return `[get_owner, loc_owner]`
    # so the refusal can name both owners; return nil for any other layout
    # (including `include` on the receiver).
    # @rbs key: [Array[Symbol], Symbol, bool]
    def prepend_split(key) #: [String, String]?
      return unless @complete

      owner, name, inherit = key
      return unless inherit

      classes = [] #: Array[[String, Prism::ClassNode, Array[Symbol], Array[Symbol]]]
      modules = [] #: Array[[String, Prism::ModuleNode, Array[Symbol], Array[Symbol]]]
      openings = Set.new #: Set[Integer]
      @roots.each do |path, root|
        collect_classes(path, root.statements, [], classes, openings, modules)
      end
      resolved = resolve_inherited(classes, owner, name)
      return unless resolved
      selected, = resolved
      return if selected == owner

      selected_openings = classes.select { _3 == selected }
      return unless selected_openings.one?
      _, class_node, _, prefix = selected_openings.fetch(0)
      body = class_node.body
      return unless body.is_a?(Prism::StatementsNode)

      prepended = body.body.filter_map do |statement|
        next unless statement.is_a?(Prism::CallNode) && statement.name == :prepend && !statement.block &&
          (statement.receiver.nil? || statement.receiver.is_a?(Prism::SelfNode))
        args = statement.arguments&.arguments
        next unless args&.one?
        constant_path_in(args.fetch(0), prefix)
      end
      prepended.each do |mod_path|
        mod_openings = modules.select { _3 == mod_path }
        next unless mod_openings.one?
        _, mod_node, _, _ = mod_openings.fetch(0)
        mod_body = mod_node.body
        next unless mod_body.is_a?(Prism::StatementsNode)
        has_const = mod_body.body.any? do |statement|
          statement.is_a?(Prism::ConstantWriteNode) && statement.name == name
        end
        return [mod_path.join("::"), selected.join("::")] if has_const
      end
      nil
    end

    # `include` on the receiver can make `const_get` and
    # `const_source_location` select the same module. The supported
    # fragment still does not check that module's declaration line, so
    # the edit stays refused. Return the module name when this layout
    # is the only one, and nil for a dynamic include, a reopening, or
    # a module that does not define the constant.
    # @rbs key: [Array[Symbol], Symbol, bool]
    def include_agreement(key) #: String?
      return unless @complete

      owner, name, inherit = key
      return unless inherit

      classes = [] #: Array[[String, Prism::ClassNode, Array[Symbol], Array[Symbol]]]
      modules = [] #: Array[[String, Prism::ModuleNode, Array[Symbol], Array[Symbol]]]
      openings = Set.new #: Set[Integer]
      @roots.each do |path, root|
        collect_classes(path, root.statements, [], classes, openings, modules)
      end
      receiver_openings = classes.select { _3 == owner }
      return unless receiver_openings.one?

      _, class_node, _, prefix = receiver_openings.fetch(0)
      body = class_node.body
      return unless body.is_a?(Prism::StatementsNode)
      return if body.body.any? { |statement| statement.is_a?(Prism::ConstantWriteNode) && statement.name == name }

      included = body.body.filter_map do |statement|
        next unless statement.is_a?(Prism::CallNode) && statement.name == :include && !statement.block &&
          (statement.receiver.nil? || statement.receiver.is_a?(Prism::SelfNode))
        args = statement.arguments&.arguments
        next unless args&.one?
        constant_path_in(args.fetch(0), prefix)
      end
      return unless included.one?

      mod_path = included.fetch(0)
      mod_openings = modules.select { _3 == mod_path }
      return unless mod_openings.one?

      _, mod_node, _, _ = mod_openings.fetch(0)
      mod_body = mod_node.body
      return unless mod_body.is_a?(Prism::StatementsNode)
      writes = mod_body.body.count { |statement| statement.is_a?(Prism::ConstantWriteNode) && statement.name == name }
      return unless writes == 1

      mod_path.join("::")
    end

    private

    # Collect statically nested class openings and record every enclosing
    # module/class opening whose constant path is well-formed.
    # @rbs path: String
    # @rbs body: Prism::Node?
    # @rbs prefix: Array[Symbol]
    # @rbs classes: Array[[String, Prism::ClassNode, Array[Symbol], Array[Symbol]]]
    # @rbs openings: Set[Integer]
    # @rbs modules: Array[[String, Prism::ModuleNode, Array[Symbol], Array[Symbol]]]?
    def collect_classes(path, body, prefix, classes, openings, modules = nil) #: void
      return unless body.is_a?(Prism::StatementsNode)
      body.body.each do |node|
        case node
        when Prism::ClassNode
          full = constant_path_in(node.constant_path, prefix)
          next unless full
          openings.add(node.object_id)
          classes << [path, node, full, prefix]
          collect_classes(path, node.body, full, classes, openings, modules)
        when Prism::ModuleNode
          full = constant_path_in(node.constant_path, prefix)
          next unless full
          openings.add(node.object_id)
          modules << [path, node, full, prefix] if modules
          collect_classes(path, node.body, full, classes, openings, modules)
        end
      end
    end

    # @rbs node: Prism::Node
    # @rbs prefix: Array[Symbol]
    def constant_path_in(node, prefix) #: Array[Symbol]?
      case node
      when Prism::ConstantReadNode
        prefix + [node.name]
      when Prism::ConstantPathNode
        if (abs = self.class.absolute_path(node))
          abs
        elsif (parent = node.parent) && (segment = node.name)
          base = constant_path_in(parent, prefix)
          base && (base + [segment])
        end
      end
    end

    # Walk the single-opening superclass chain starting at `owner` until the
    # first class that directly declares `name`. Every class visited up to and
    # including the defining owner must have one opening, no mixins, and an
    # established load order from its subclass.
    # @rbs classes: Array[[String, Prism::ClassNode, Array[Symbol], Array[Symbol]]]
    # @rbs owner: Array[Symbol]
    # @rbs name: Symbol
    def resolve_inherited(classes, owner, name) #: [Array[Symbol], Set[Array[Symbol]]]?
      visited = Set.new #: Set[Array[Symbol]]
      current = owner
      loop do
        return if visited.include?(current)
        openings = classes.select { _3 == current }
        return unless openings.one?
        visited.add(current)

        decls = direct_declarations(openings, name)
        if decls.any?
          return unless decls.one?
          _, node, _, prefix = openings.fetch(0)
          parent_path = resolve_superclass_name(node.superclass, prefix, classes)
          visited.add(parent_path) if parent_path
          return [current, visited]
        end

        next_owner = superclass_of(classes, current)
        return unless next_owner
        current = next_owner
      end
    end

    # @rbs openings: Array[[String, Prism::ClassNode, Array[Symbol], Array[Symbol]]]
    # @rbs name: Symbol
    def direct_declarations(openings, name) #: Array[[String, Prism::Location]]
      openings.flat_map do |path, node, _, _|
        body = node.body
        found = [] #: Array[[String, Prism::Location]]
        next found unless body.is_a?(Prism::StatementsNode)
        body.body.each do |statement|
          found << [path, statement.name_loc] if statement.is_a?(Prism::ConstantWriteNode) && statement.name == name
        end
        found
      end
    end

    # Resolve a superclass expression: explicit absolute paths (`::A::Base`)
    # resolve directly; unqualified names at top level resolve to `[:Base]`;
    # unqualified names inside a namespace resolve to `prefix + [:Base]` only
    # when no outer namespace defines `:Base`.
    # @rbs superclass: Prism::Node?
    # @rbs prefix: Array[Symbol]
    # @rbs classes: Array[[String, Prism::ClassNode, Array[Symbol], Array[Symbol]]]
    def resolve_superclass_name(superclass, prefix, classes) #: Array[Symbol]?
      return unless superclass
      if (abs = self.class.absolute_path(superclass))
        return abs
      end
      return unless superclass.is_a?(Prism::ConstantReadNode)
      return [superclass.name] if prefix.empty?

      nested = prefix + [superclass.name]
      return nested if classes.any? { _3 == nested } && classes.none? { _3 == [superclass.name] }
      nil
    end

    # Inherited lookup requires each step's single superclass opening to end
    # earlier in the same file, or in another project file loaded earlier by a
    # top-level `require_relative` with no `require`/`require_relative` in the
    # parent file.
    # @rbs classes: Array[[String, Prism::ClassNode, Array[Symbol], Array[Symbol]]]
    # @rbs owner: Array[Symbol]
    def superclass_of(classes, owner) #: Array[Symbol]?
      child = classes.select { _3 == owner }
      return unless child.one?
      path, node, _, prefix = child.fetch(0)
      parent = resolve_superclass_name(node.superclass, prefix, classes)
      return if parent.nil? || parent == owner
      found = classes.select { _3 == parent }
      return unless found.one?
      parent_path, parent_node, _, _ = found.fetch(0)
      same_file = parent_path == path && parent_node.location.end_offset <= node.location.start_offset
      return unless same_file || loaded_before?(path, node, parent_path)

      parent
    end

    # @rbs path: String
    # @rbs node: Prism::ClassNode
    # @rbs target_path: String
    def loaded_before?(path, node, target_path) #: bool
      root = @roots[path]
      parent_root = @roots[target_path]
      return false unless root && parent_root
      target = File.expand_path(target_path, @root)
      base = File.dirname(File.expand_path(path, @root))
      required = root.statements.body.any? do |statement|
        next false unless statement.location.end_offset <= node.location.start_offset
        require_relative_target(statement, base) == target
      end
      return false unless required

      !parent_root.statements.body.any? do |statement|
        statement.is_a?(Prism::CallNode) && statement.receiver.nil? && %i[require require_relative].include?(statement.name)
      end
    end

    # @rbs node: Prism::Node
    # @rbs base: String
    def require_relative_target(node, base) #: String?
      return unless node.is_a?(Prism::CallNode) && node.receiver.nil? && node.name == :require_relative && !node.block
      args = node.arguments&.arguments
      return unless args && args.one? && (arg = args.fetch(0)).is_a?(Prism::StringNode)
      rel = arg.unescaped
      rel = "#{rel}.rb" unless rel.end_with?(".rb")
      File.expand_path(rel, base)
    end

    # A mixin can come between the receiver and its superclass. Accept only
    # an implicit or self receiver directly in a top-level script or in the
    # body of a class or module that is not in `targets`.
    # @rbs root: Prism::ProgramNode
    # @rbs targets: Set[Array[Symbol]]
    def mixed?(root, targets) #: bool
      safe = Set.new #: Set[Integer]
      scopes = [root.statements] #: Array[Prism::Node?]
      # @type var collect_safe: ^(Prism::Node?, Array[Symbol]) -> void
      collect_safe = ->(body, prefix) do
        next unless body.is_a?(Prism::StatementsNode)
        body.body.each do |node|
          next unless node.is_a?(Prism::ClassNode) || node.is_a?(Prism::ModuleNode)
          full = constant_path_in(node.constant_path, prefix)
          next unless full
          scopes << node.body unless targets.include?(full)
          collect_safe.call(node.body, full)
        end
      end
      collect_safe.call(root.statements, [])
      scopes.each do |scope|
        next unless scope.is_a?(Prism::StatementsNode)
        scope.body.each { safe.add(_1.object_id) }
      end
      !!root.breadth_first_search do |node|
        next false unless node.is_a?(Prism::CallNode) && MIXINS.include?(node.name)
        receiver = node.receiver
        !(receiver.nil? || receiver.is_a?(Prism::SelfNode)) || !safe.include?(node.object_id)
      end
    end

    # @rbs node: Prism::Node
    # @rbs name: Symbol
    # @rbs owners: Set[Symbol]
    # @rbs openings: Set[Integer]
    # @rbs direct: Set[Integer]
    def uncertain?(node, name, owners, openings, direct) #: bool
      case node
      when Prism::ConstantWriteNode
        owners.include?(node.name) || (node.name == name && !direct.include?(node.object_id))
      when Prism::ConstantAndWriteNode, Prism::ConstantOrWriteNode, Prism::ConstantOperatorWriteNode, Prism::ConstantTargetNode
        node.name == name || owners.include?(node.name)
      when Prism::ConstantPathWriteNode, Prism::ConstantPathAndWriteNode, Prism::ConstantPathOrWriteNode,
           Prism::ConstantPathOperatorWriteNode
        disputed?(node.target.name, name, owners)
      when Prism::ConstantPathTargetNode
        disputed?(node.name, name, owners)
      when Prism::ClassNode, Prism::ModuleNode
        path = node.constant_path
        return true unless path.is_a?(Prism::ConstantReadNode) || path.is_a?(Prism::ConstantPathNode)
        path.name == name || (disputed?(path.name, name, owners) && !openings.include?(node.object_id))
      when Prism::DefNode
        PROTOCOL.include?(node.name)
      when Prism::AliasMethodNode, Prism::UndefNode
        true
      when Prism::CallNode
        MUTATIONS.include?(node.name) || ambiguous_accessor?(node)
      else
        false
      end
    end

    # @rbs written: Symbol?
    # @rbs name: Symbol
    # @rbs owners: Set[Symbol]
    def disputed?(written, name, owners) #: bool
      written.nil? || written == name || owners.include?(written)
    end

    # @rbs node: Prism::CallNode
    def ambiguous_accessor?(node) #: bool
      return false unless %i[attr attr_reader attr_writer attr_accessor].include?(node.name)
      args = node.arguments&.arguments
      return true unless args && !node.block

      args.any? do |arg|
        case arg
        when Prism::SymbolNode, Prism::StringNode then PROTOCOL.include?(arg.unescaped.to_sym)
        else true
        end
      end
    end
  end
end
