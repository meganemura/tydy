# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # A literal own-table query can use an unchanged declaration's location.
  # Keep the query guarded when the project Ruby admits another binding.
  class ConstantLocation
    MUTATIONS = (InlineCall::LOOKUP + %i[const_set remove_const autoload load send __send__ public_send
      delegate delegate_missing_to def_delegator def_delegators]).freeze #: Array[Symbol]
    PROTOCOL = %i[const_source_location const_missing const_added method_missing respond_to_missing?].freeze #: Array[Symbol]

    # @rbs query: Prism::CallNode
    def self.direct_query(query) #: [Symbol, Symbol]?
      return unless query.name == :const_source_location && !query.block && !query.safe_navigation?
      receiver = query.receiver
      return unless receiver.is_a?(Prism::ConstantPathNode) && !receiver.parent && (owner = receiver.name)
      args = query.arguments&.arguments
      return unless args&.size == 2
      name, inherit = args
      return unless name.is_a?(Prism::SymbolNode) && /\A[A-Z][a-zA-Z0-9_]*\z/.match?(name.unescaped) &&
        inherit.is_a?(Prism::FalseNode)

      [owner, name.unescaped.to_sym]
    end

    # @rbs @roots: Hash[String, Prism::ProgramNode]
    # @rbs @complete: bool

    # @rbs source: Source
    # @rbs edited_path: String
    # @rbs candidate: Prism::ProgramNode?
    def initialize(source, edited_path, candidate: nil) #: void
      trees = source.ruby_paths_with(edited_path).to_h { [_1, source.tree(_1)] }
      @complete = trees.values.all?(&:success?)
      @roots = trees.transform_values(&:value)
      @roots[edited_path] = candidate if candidate
    end

    # @rbs key: [Symbol, Symbol]
    def declaration(key) #: [String, Prism::Location]?
      return unless @complete

      owner, name = key
      classes = @roots.flat_map do |path, root|
        root.statements.body.filter_map do |node|
          if node.is_a?(Prism::ClassNode) && (class_name = root_name(node.constant_path))
            [path, node, class_name] #: [String, Prism::ClassNode, Symbol]
          end
        end
      end
      owners = Set[owner]
      direct = Set.new #: Set[Integer]
      declarations = [] #: Array[[String, Prism::Location]]
      classes.each do |path, node, class_name|
        body = node.body
        next unless body.is_a?(Prism::StatementsNode)
        body.body.each do |statement|
          next unless statement.is_a?(Prism::ConstantWriteNode) && statement.name == name
          owners.add(class_name)
          direct.add(statement.object_id)
          declarations << [path, statement.name_loc] if class_name == owner
        end
      end
      return unless declarations.one?

      openings = classes.to_set { |_, node, _| node.object_id }
      return if @roots.values.any? do |root|
        root.breadth_first_search { uncertain?(_1, name, owners, openings, direct) }
      end

      declarations.first
    end

    private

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
