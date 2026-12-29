# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # What the project's Ruby may make nil answer. A call on `Owner | nil` is
  # read as a call on Owner because nil raises, and the signatures say what
  # nil answers only where someone wrote it there: a class may be reopened
  # in a file no signature follows. It says no only from what the texts
  # show. Anything that may give nil a method it cannot name counts, but for
  # a script that never runs with the project's code, which counts for the
  # calls in it alone (OwnScripts).
  class NilTexts
    # @rbs @source: Source
    # @rbs @hierarchy: Hierarchy
    # @rbs @found: Array[[String?, String, String]]?
    # @rbs @scripts: OwnScripts

    # Where nil finds a method, beside the modules that a text mixes in.
    ANCESTORS = %w[::NilClass ::Object ::Kernel ::BasicObject].freeze #: Array[String]
    # The calls that take a class only to compare it with one, or to read it.
    READS = %i[is_a? kind_of? instance_of? === == != eql? equal? name to_s inspect hash instance_methods instance_method method_defined? public_method_defined?
      private_method_defined? public_instance_methods ancestors instance_of allow_instance_of].freeze #: Array[Symbol]
    # The calls that give a class or an object a method, by a name or by a module.
    MAKES = %i[define_method define_singleton_method alias_method attr_reader attr_accessor attr_writer attr delegate include prepend extend class_eval class_exec
      module_eval module_exec instance_eval instance_exec singleton_class refine send public_send __send__].freeze #: Array[Symbol]

    # @rbs source: Source
    # @rbs hierarchy: Hierarchy
    def initialize(source, hierarchy) #: void
      @source = source
      @hierarchy = hierarchy
      @scripts = OwnScripts.new(source)
    end

    # The place of a text that may make nil answer the name at a call in the
    # file, or nil.
    # @rbs name: String
    # @rbs path: String
    def answers(name, path) #: String?
      found.find { |given, file, _| (given.nil? || given == name || given == "method_missing") && (file == path || !@scripts.include?(file)) }&.last
    end

    private

    # Each method that a text gives nil, with its file and place. The name is nil
    # where the text may give any.
    def found #: Array[[String?, String, String]]
      @found ||= @source.ruby_paths.flat_map do |path|
        found = [] #: Array[[String?, String, String]]
        next found unless @source.text(path).match?(/\b(?:NilClass|Object|Kernel|nil|include|extend|prepend)\b|^\s*def\b/)
        rows = [] #: Array[[String?, Integer]]
        @source.each_visit(path) { |v| read(v, rows) }
        rows.each { |name, line| found << [name, path, "#{path}:#{line}"] }
        found
      end
    end

    # @rbs v: Source::Visit
    # @rbs rows: Array[[String?, Integer]]
    def read(v, rows) #: void
      node = v.node
      line = node.location.start_line
      mine = ANCESTORS.include?(v.owner) && !v.singleton
      case node
      when Prism::DefNode
        rows << [node.name.to_s, line] if node.receiver.is_a?(Prism::NilNode) || (node.receiver.nil? && mine)
      when Prism::AliasMethodNode
        name = node.new_name
        rows << [name.is_a?(Prism::SymbolNode) ? name.unescaped : nil, line] if mine
      when Prism::SingletonClassNode
        rows << [nil, line] if node.expression.is_a?(Prism::NilNode)
      when Prism::CallNode then read_call(v, node, rows)
      when Prism::ConstantWriteNode, Prism::ArrayNode, Prism::AssocNode, Prism::LocalVariableWriteNode, Prism::InstanceVariableWriteNode
        # A class kept as a value may be opened wherever it goes.
        rows << [nil, line] if node.compact_child_nodes.any? { nil_class?(_1) }
      end
    end

    # @rbs v: Source::Visit
    # @rbs node: Prism::CallNode
    # @rbs rows: Array[[String?, Integer]]
    def read_call(v, node, rows) #: void
      receiver = node.receiver
      line = node.location.start_line
      arguments = Array(node.arguments&.arguments)
      return if READS.include?(node.name)
      on_nil = receiver.is_a?(Prism::NilNode) || nil_class?(receiver)
      # `include Quiet` at the top of a file mixes it into Object, and in a
      # block there, as of `describe`, into what runs the block.
      on_ancestor = receiver.nil? ? ANCESTORS.include?(v.owner) && (v.scopes.empty? || v.owner != "::Object") && !v.singleton : ancestor?(receiver)
      if (on_nil || on_ancestor) && MAKES.include?(node.name)
        rows.concat(made(node, arguments).map { [_1, line] })
      elsif arguments.any? { nil_class?(_1) }
        rows << [nil, line]
      end
    end

    # The names that a call gives, or nil for one that may give any.
    # @rbs node: Prism::CallNode
    # @rbs arguments: Array[Prism::Node]
    def made(node, arguments) #: Array[String?]
      case node.name
      # Extending a class gives the class methods, and at the top of a file
      # the main object, never nil.
      when :extend then node.receiver.is_a?(Prism::NilNode) ? arguments.flat_map { mixed(_1, %i[extend_object extended]) } : []
      when :include then arguments.flat_map { mixed(_1, %i[append_features included]) }
      when :prepend then arguments.flat_map { mixed(_1, %i[prepend_features prepended]) }
      when :class_eval, :class_exec, :module_eval, :module_exec, :instance_eval, :instance_exec, :singleton_class, :refine, :send, :public_send, :__send__ then [nil]
      when :define_method, :define_singleton_method, :alias_method then [literal(arguments.first)]
      else arguments.reject { _1.is_a?(Prism::KeywordHashNode) }.map { literal(_1) }
      end
    end

    # The names that a module mixed into nil gives it, or nil for any name
    # where no signature declares the module. A script of an old Rails app
    # starts with `include FileUtils`, so a module that any name could come
    # from would take the answer away from every call.
    # @rbs node: Prism::Node
    # @rbs hooks: Array[Symbol]
    def mixed(node, hooks) #: Array[String?]
      name = constant(node) or return [nil]
      remaining = hooks_to_check(name, hooks) or return [nil]
      names = @hierarchy.module_names(name, remaining)
      if !names && hooks.include?(:included) && node.is_a?(Prism::ConstantReadNode)
        local = LocalMixin.new(@source, name, @hierarchy).names
        names = local if local && !@hierarchy.known?("::#{name}")
      end
      return [nil] unless names
      names
    end

    # A project's signature can omit a singleton method written in its
    # Ruby. Count a hook on Module too, since every module can inherit it.
    # @rbs name: String
    # @rbs hooks: Array[Symbol]
    def hooks_to_check(name, hooks) #: Array[Symbol]?
      leaf = name.split("::").last
      remaining = hooks.dup
      words = hooks.map(&:to_s)
      @source.ruby_paths.each do |path|
        text = @source.text(path)
        next unless words.any? { text.include?(_1) } || text.b.match?(/Module|define_method|define_singleton_method|alias_method|\\/n)
        return unless @source.tree(path).success?
        @source.marks(path).each do |visit|
          node = visit.node
          # A hook can be installed on Module itself or in a module
          # prepended to it. Neither has to mention the helper by name.
          # Module.new makes a different object.
          case node
          when Prism::ClassNode, Prism::ModuleNode
            return if constant(node.constant_path) == "Module"
          when Prism::SymbolNode, Prism::StringNode
            return if words.include?(node.unescaped)
          when Prism::AliasMethodNode
            key = literal(node.new_name)
            return if !key || words.include?(key)
          when Prism::CallNode
            return if constant(node.receiver) == "Module" && node.name != :new
            if %i[define_method define_singleton_method alias_method].include?(node.name)
              key = literal(node.arguments&.arguments&.first)
              return if !key || words.include?(key)
            end
          end
          next unless node.is_a?(Prism::DefNode) && hooks.include?(node.name)
          receiver = node.receiver
          if receiver && !receiver.is_a?(Prism::SelfNode)
            owner = constant(receiver)
            return unless owner && owner.split("::").last != leaf
          elsif receiver || visit.singleton
            return if visit.owner.end_with?("::(object)")
            next unless visit.owner.split("::").last == leaf
            return unless visit.owner == "::#{name}" && visit.scopes.empty? && receiver && empty_notification?(node)
            return unless remaining.delete(node.name)
          else
            # A module with an instance method can supply a hook by
            # extension, with no singleton def in the helper itself.
            return nil
          end
        end
      end
      remaining
    end

    # An empty notification cannot add methods. Even an empty replacement
    # of append_features can change what gets mixed in.
    # @rbs node: Prism::DefNode
    def empty_notification?(node) #: bool
      return false unless %i[included prepended extended].include?(node.name)
      params = node.parameters&.compact_child_nodes
      return false unless params && params.one? && params.first.is_a?(Prism::RequiredParameterNode)
      body = node.body
      !body || (body.is_a?(Prism::StatementsNode) && body.body.one? && body.body.first.is_a?(Prism::NilNode))
    end

    # @rbs node: Prism::Node?
    def literal(node) #: String?
      node.unescaped if node.is_a?(Prism::SymbolNode) || node.is_a?(Prism::StringNode)
    end

    # @rbs node: Prism::Node?
    def nil_class?(node) #: bool
      constant(node) == "NilClass"
    end

    # @rbs node: Prism::Node?
    def ancestor?(node) #: bool
      ANCESTORS.include?("::#{constant(node)}")
    end

    # @rbs node: Prism::Node?
    def constant(node) #: String?
      node.slice.delete_prefix("::") if node.is_a?(Prism::ConstantReadNode) || node.is_a?(Prism::ConstantPathNode)
    end
  end
end
