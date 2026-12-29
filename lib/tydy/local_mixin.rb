# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # A command can mix a module from a sibling file into Object. Only
  # count the module's own names when every mention is the declaration
  # or a direct include after requiring that same file.
  class LocalMixin
    # @rbs @source: Source
    # @rbs @hierarchy: Hierarchy
    # @rbs @name: String

    # @rbs source: Source
    # @rbs name: String
    # @rbs hierarchy: Hierarchy
    def initialize(source, name, hierarchy) #: void
      @source = source
      @name = name
      @hierarchy = hierarchy
    end

    # Constant lookup and dynamic definitions can reach the module
    # without spelling its name.
    INDIRECT = /\b(?:ObjectSpace|included_modules|instance_method|public_instance_method|singleton_method|nesting|TracePoint|const_get|const_set|remove_const|autoload|safe_constantize|eval|module_eval|class_eval|class_exec|module_exec)\b/n
    CHANGES = %i[include prepend extend define_method define_singleton_method attr attr_reader attr_writer attr_accessor
      module_function alias_method instance_eval instance_exec binding delegate singleton_class].freeze #: Array[Symbol]

    def names #: Array[String]?
      return unless @name.match?(/\A[A-Z]\w+\z/)
      file = nil #: String?
      names = nil #: Array[String]?
      uses = {} #: Hash[String, Prism::CallNode]
      @source.ruby_paths.each do |path|
        text = @source.text(path).b
        return if text.match?(INDIRECT)
        return if text.include?("constantize") && !unused_lookup?(path)
        next unless text.include?(@name)
        return unless text.scan(@name).one? && regular?(path)
        tree = @source.tree(path)
        return unless tree.success?
        statements = tree.value.statements.body
        mention = statements.find { _1.slice.b.include?(@name) }
        if mention.is_a?(Prism::ModuleNode) && mention.constant_path.slice == @name
          return if file || !statements.all? { _1.equal?(mention) || require_call?(_1, :require) }
          file = path
          names = methods_of(mention)
        elsif mention.is_a?(Prism::CallNode) && uses_module?(mention)
          uses[path] = mention
        else
          return
        end
      end
      return unless file && names && !uses.empty?
      return if @source.ruby_paths.any? { exposes_module?(_1, names) }
      return if @source.template_paths.any? do |path|
        text = @source.text(path).b
        text.include?(@name) || text.match?(INDIRECT) || text.match?(/\b(?:ancestors|constantize)\b|\b(?:public_)?method\s*\(/n)
      end
      return unless uses.all? { |path, call| loads_first?(path, call, file) }
      names
    rescue SystemCallError, ArgumentError
      nil
    end

    private

    # The mixin is also visible to reflection. A bound method can give
    # its owner away, including by a name spelled with an escape.
    # Module#ancestors has no parameters. A required positional string
    # therefore belongs to a different call.
    # @rbs path: String
    # @rbs names: Array[String]
    def exposes_module?(path, names) #: bool
      return false unless @source.text(path).b.match?(/ancestors|method|\\/n)
      return true unless @source.tree(path).success?
      keys = Set.new #: Set[Integer]
      @source.marks(path).any? do |visit|
        node = visit.node
        case node
        when Prism::CallNode
          args = node.arguments&.arguments
          case node.name
          when :[]
            # A single string in headers["method"] is a key. Only
            # exclude that node, since send("method", name) can get
            # a Method from another occurrence on the very same line.
            if args && args.one? && args.first.is_a?(Prism::StringNode) && node.receiver.is_a?(Prism::LocalVariableReadNode)
              keys << args.first.object_id
            end
            false
          when :ancestors
            !args || !args.one? || !args.first.is_a?(Prism::StringNode)
          when :method, :public_method
            next false unless args
            name = args.first
            !name.is_a?(Prism::SymbolNode) && !name.is_a?(Prism::StringNode) || names.include?(name.unescaped)
          else false
          end
        when Prism::SymbolNode, Prism::StringNode
          next false if node.is_a?(Prism::SymbolNode) && node.closing == ":"
          next false if node.unescaped == "method" && keys.include?(node.object_id)
          %w[method public_method ancestors included_modules instance_method public_instance_method nesting].include?(node.unescaped)
        else false
        end
      end
    end

    # The result must go straight to a call the helper module cannot
    # answer, without escaping to an assignment, an argument or a block.
    # @rbs path: String
    def unused_lookup?(path) #: bool
      tree = @source.tree(path)
      return false unless tree.success?
      used = 0
      @source.marks(path).each do |visit|
        node = visit.node
        next unless node.is_a?(Prism::CallNode)
        lookup = node.receiver
        next unless lookup.is_a?(Prism::CallNode) && lookup.name == :constantize
        return false unless lookup.receiver && !lookup.arguments && !lookup.block && !node.block
        return false unless Array(node.arguments&.arguments).all? { _1.is_a?(Prism::LocalVariableReadNode) }
        return false unless @hierarchy.raises_on?("::Module", node.name.to_s)
        changes = /\b(?:class\s+(?:::)?(?:Module|Object|BasicObject)|module\s+(?:::)?Kernel|refine\s+(?:::)?Module)\b|\bdef\s+(?:self\.)?#{Regexp.escape(node.name.to_s)}(?!\w)/n
        return false if @source.ruby_paths.any? { @source.text(_1).b.match?(changes) }
        used += 1
      end
      used == @source.text(path).b.scan("constantize").size
    end

    # @rbs path: String
    def regular?(path) #: bool
      full = File.expand_path(path, File.realpath(@source.root))
      path.end_with?(".rb") && full == File.realpath(full) && File.stat(full).nlink == 1
    end

    # @rbs node: Prism::Node
    # @rbs name: Symbol
    def require_call?(node, name) #: bool
      return false unless node.is_a?(Prism::CallNode) && node.name == name && !node.receiver && !node.block
      args = node.arguments&.arguments
      !!(args && args.one? && args.first.is_a?(Prism::StringNode))
    end

    # @rbs call: Prism::CallNode
    def uses_module?(call) #: bool
      args = call.arguments&.arguments
      !!(call.name == :include && !call.receiver && !call.block && args && args.one? && args.first.slice == @name)
    end

    # @rbs path: String
    # @rbs call: Prism::CallNode
    # @rbs file: String
    def loads_first?(path, call, file) #: bool
      return false unless File.dirname(path) == File.dirname(file)
      @source.tree(path).value.statements.body.take_while { !_1.equal?(call) }.any? do |node|
        next false unless node.is_a?(Prism::CallNode) && require_call?(node, :require_relative)
        arg = node.arguments&.arguments&.first
        arg.is_a?(Prism::StringNode) && arg.unescaped.delete_suffix(".rb") == File.basename(file, ".rb")
      end
    end

    # @rbs node: Prism::ModuleNode
    def methods_of(node) #: Array[String]?
      body = node.body
      return unless body.is_a?(Prism::StatementsNode)
      names = [] #: Array[String]
      body.body.each do |statement|
        case statement
        when Prism::DefNode
          return if statement.receiver
          names << statement.name.to_s
        when Prism::ConstantWriteNode
          return unless literal_path?(statement.value)
        else return
        end
      end
      # Even the body of a method can install another method.
      nodes = node.compact_child_nodes
      nodes.each do |child|
        case child
        when Prism::DefNode then return unless body.body.include?(child)
        when Prism::ModuleNode, Prism::ClassNode, Prism::SingletonClassNode, Prism::AliasMethodNode, Prism::UndefNode then return
        when Prism::CallNode then return if CHANGES.include?(child.name) || Source::DISPATCH.include?(child.name)
        end
        nodes.concat(child.compact_child_nodes)
      end
      names
    end

    # @rbs value: Prism::Node
    def literal_path?(value) #: bool
      return true if value.is_a?(Prism::StringNode) || value.is_a?(Prism::IntegerNode)
      return false unless value.is_a?(Prism::CallNode) && value.receiver&.slice == "File" && !value.block
      args = value.arguments&.arguments
      return false unless args && args.size == 2
      a, b = args
      (value.name == :expand_path && a.is_a?(Prism::StringNode) && b&.slice == "__dir__") ||
        (value.name == :join && a.is_a?(Prism::ConstantReadNode) && b.is_a?(Prism::StringNode))
    end
  end
end
