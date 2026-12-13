# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # A literal location query on a top-level class can use an unchanged
  # declaration's location: the receiver's own declaration, or with inherited
  # lookup its direct superclass's. Keep the query guarded when the project
  # Ruby admits another binding or another ancestor.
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
    def self.direct_query(query) #: [Symbol, Symbol, bool]?
      return unless query.name == :const_source_location && !query.block && !query.safe_navigation?
      receiver = query.receiver
      return unless receiver.is_a?(Prism::ConstantPathNode) && !receiver.parent && (owner = receiver.name)
      args = query.arguments&.arguments
      return unless args && [1, 2].include?(args.size)
      name, inherit = args
      return unless name.is_a?(Prism::SymbolNode) && /\A[A-Z][a-zA-Z0-9_]*\z/.match?(name.unescaped)
      return unless inherit.nil? || inherit.is_a?(Prism::FalseNode) || inherit.is_a?(Prism::TrueNode)

      [owner, name.unescaped.to_sym, !inherit.is_a?(Prism::FalseNode)]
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

    # @rbs key: [Symbol, Symbol, bool]
    def declaration(key) #: [String, Prism::Location]?
      return unless @complete

      owner, name, inherit = key
      classes = @roots.flat_map do |path, root|
        root.statements.body.filter_map do |node|
          if node.is_a?(Prism::ClassNode) && (class_name = root_name(node.constant_path))
            [path, node, class_name] #: [String, Prism::ClassNode, Symbol]
          end
        end
      end
      if inherit
        resolved = resolve_inherited(classes, owner, name)
        return unless resolved
        selected, mixin_targets = resolved
        owners = mixin_targets.dup
      else
        selected = owner
        mixin_targets = Set.new #: Set[Symbol]
        owners = Set[owner]
      end
      direct = Set.new #: Set[Integer]
      declarations = [] #: Array[[String, Prism::Location]]
      classes.each do |path, node, class_name|
        body = node.body
        next unless body.is_a?(Prism::StatementsNode)
        body.body.each do |statement|
          next unless statement.is_a?(Prism::ConstantWriteNode) && statement.name == name
          owners.add(class_name)
          direct.add(statement.object_id)
          declarations << [path, statement.name_loc] if class_name == selected
        end
      end
      return unless declarations.one?

      openings = classes.to_set { |_, node, _| node.object_id }
      return if @roots.values.any? do |root|
        root.breadth_first_search { uncertain?(_1, name, owners, openings, direct) }
      end
      return if inherit && @roots.values.any? { mixed?(_1, mixin_targets) }

      declarations.first
    end

    private

    # Walk the single-opening superclass chain starting at `owner` until the
    # first class that directly declares `name`. Every class visited up to and
    # including the defining owner must have one opening, no mixins, and an
    # established load order from its subclass.
    # @rbs classes: Array[[String, Prism::ClassNode, Symbol]]
    # @rbs owner: Symbol
    # @rbs name: Symbol
    def resolve_inherited(classes, owner, name) #: [Symbol, Set[Symbol]]?
      visited = Set.new #: Set[Symbol]
      current = owner
      loop do
        return if visited.include?(current)
        openings = classes.select { _3 == current }
        return unless openings.one?
        visited.add(current)

        decls = direct_declarations(openings, name)
        if decls.any?
          return unless decls.one?
          parent = openings.fetch(0)[1].superclass
          parent_name = parent && root_name(parent)
          visited.add(parent_name) if parent_name
          return [current, visited]
        end

        next_owner = superclass_of(classes, current)
        return unless next_owner
        current = next_owner
      end
    end

    # @rbs openings: Array[[String, Prism::ClassNode, Symbol]]
    # @rbs name: Symbol
    def direct_declarations(openings, name) #: Array[[String, Prism::Location]]
      openings.flat_map do |path, node, _|
        body = node.body
        next [] unless body.is_a?(Prism::StatementsNode)
        body.body.filter_map do |statement|
          [path, statement.name_loc] if statement.is_a?(Prism::ConstantWriteNode) && statement.name == name
        end
      end
    end

    # Inherited lookup is modelled for one step: the receiver's only opening
    # names a top-level superclass whose only opening ends earlier in the
    # same file, or in another project file loaded earlier by a top-level
    # `require_relative` with no `require`/`require_relative` in the parent file.
    # CRuby then searches the receiver and that superclass first.
    # @rbs classes: Array[[String, Prism::ClassNode, Symbol]]
    # @rbs owner: Symbol
    def superclass_of(classes, owner) #: Symbol?
      child = classes.select { _3 == owner }
      return unless child.one?
      path, node, = child.first
      parent = node.superclass && root_name(node.superclass)
      return if parent.nil? || parent == owner
      found = classes.select { _3 == parent }
      return unless found.one?
      parent_path, parent_node, = found.first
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
    # body of a class or module that is neither of the two owners.
    # @rbs root: Prism::ProgramNode
    # @rbs targets: Set[Symbol]
    def mixed?(root, targets) #: bool
      safe = Set.new #: Set[Integer]
      scopes = [root.statements] #: Array[Prism::Node?]
      root.breadth_first_search do |node|
        if (node.is_a?(Prism::ClassNode) || node.is_a?(Prism::ModuleNode)) && !targets.include?(root_name(node.constant_path))
          scopes << node.body
        end
        false
      end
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
    def root_name(node) #: Symbol?
      case node
      when Prism::ConstantReadNode
        node.name
      when Prism::ConstantPathNode
        node.name unless node.parent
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
