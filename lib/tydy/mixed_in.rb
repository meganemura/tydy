# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # What a module gives nil once a text mixes it into an ancestor of nil:
  # its methods, or any name where a hook of the module, of a module inside
  # it, or of Module may add others. It lists the uses of the module that
  # are known to add no hook, and every other use counts. A list of the ways
  # to add one would never end: a block, a second constant, a send.
  class MixedIn
    # @rbs @source: Source
    # @rbs @hierarchy: Hierarchy
    # @rbs @texts: Hash[[String, Array[Symbol]], Text]

    # What the texts say of one module: the instance methods they write, the
    # modules they mix into it, the hooks they write as empty, and the first
    # place that may add a hook.
    class Text
      attr_reader :names #: Array[String]
      attr_reader :inner #: Array[[String, String, Symbol, bool, String]]
      attr_reader :empty #: Array[Symbol]
      attr_accessor :place #: String?
      # The first place that changes the module where an instance method
      # runs on the module itself, and whether the body makes that so.
      attr_accessor :on_itself #: String?
      attr_accessor :extends_itself #: bool

      # @rbs @names: Array[String]
      # @rbs @inner: Array[[String, String, Symbol, bool, String]]
      # @rbs @empty: Array[Symbol]
      # @rbs @place: String?
      # @rbs @on_itself: String?
      # @rbs @extends_itself: bool

      def initialize #: void
        @names = []
        @inner = []
        @empty = []
        @place = nil
        @on_itself = nil
        @extends_itself = false
      end
    end

    # The hooks that each way to mix a module in runs on it.
    HOOKS = { include: %i[append_features included], prepend: %i[prepend_features prepended], extend: %i[extend_object extended] }.freeze #: Hash[Symbol, Array[Symbol]]
    # Ruby runs these on any module while its body grows.
    GROWING = %i[method_added singleton_method_added const_added].freeze #: Array[Symbol]
    EVERY = (HOOKS.values.flatten + GROWING).freeze #: Array[Symbol]
    # A signature does not say here how a module came behind another.
    BEHIND = (EVERY - HOOKS.fetch(:extend)).freeze #: Array[Symbol]
    # Only these tell a module that something happened. An empty body for
    # one of the others changes what gets mixed in.
    NOTICES = (%i[included prepended extended] + GROWING).freeze #: Array[Symbol]
    # The calls that only read the module, as the receiver or an argument.
    READS = (NilTexts::READS + %i[include? < <= > >= <=> private_instance_methods public_instance_method constants const_get const_defined? const_source_location
      respond_to? class frozen? object_id nesting assert_kind_of assert_instance_of assert_includes be_a be_an be_a_kind_of be_kind_of be_an_instance_of
      be_instance_of puts p print warn assert_respond_to describe context allow expect stub stubs expects unstub]).freeze #: Array[Symbol]
    # The calls in a body that change which code sees a method, or load a file.
    PLAIN = %i[private public protected module_function private_class_method public_class_method private_constant require require_relative autoload freeze refine raise].freeze #: Array[Symbol]
    READERS = %i[attr_reader attr_accessor attr_writer attr delegate].freeze #: Array[Symbol]
    DEFINERS = %i[define_method define_singleton_method alias_method].freeze #: Array[Symbol]
    # The calls that run or hand on the method that a literal names.
    SENDS = %i[method public_method send public_send __send__].freeze #: Array[Symbol]
    # The calls on self that may give the module a method, or hand it on.
    CHANGES = (NilTexts::MAKES - HOOKS.keys - READERS - DEFINERS - %i[refine] + %i[eval binding method public_method tap then yield_self itself]).freeze #: Array[Symbol]

    # @rbs source: Source
    # @rbs hierarchy: Hierarchy
    def initialize(source, hierarchy) #: void
      @source = source
      @hierarchy = hierarchy
      @texts = {}
    end

    # The names that the module gives, or nil for any name, with the place
    # that may add them where it is not the line that mixes the module in.
    # @rbs name: String
    # @rbs way: Symbol
    def names(name, way) #: [Array[String]?, String?]
      everyone = text("Module", EVERY)
      return [nil, everyone.place] if everyone.place
      _, place = mixed(everyone, [], true)
      return [nil, place] if place
      found(name, HOOKS.fetch(way) + GROWING, [])
    end

    private

    # @rbs name: String
    # @rbs hooks: Array[Symbol]
    # @rbs seen: Array[String]
    # @rbs itself: bool
    def found(name, hooks, seen, itself: false) #: [Array[String]?, String?]
      return [[], nil] if seen.include?(name)
      text = text(name, hooks)
      return [nil, text.place] if text.place
      itself ||= text.extends_itself
      return [nil, text.on_itself] if text.on_itself && itself
      names = @hierarchy.module_names(name, hooks - text.empty, EVERY)
      names ||= [] if only_written?(name) #: Array[String]?
      return [nil, nil] unless names
      names += text.names.reject { @hierarchy.instance_member?(name, _1) }
      more, place = mixed(text, seen + [name], itself)
      return [nil, place] unless more
      @hierarchy.modules_behind(name).each do |behind|
        known, place = found(behind, BEHIND, seen + [name], itself: itself)
        return [nil, place] unless known
      end
      [(names + more).uniq, nil]
    end

    # Whether the project's Ruby alone makes the module, so that its text shows
    # all that the module gives. No signature may declare it, as with one in
    # a folder that the type checker does not read, and no library or file of
    # Ruby's own may write a module of that last name, which could be the same.
    # @rbs name: String
    def only_written?(name) #: bool
      @source.given_sites.modules.key?("::#{name}") && !@hierarchy.module_builder(name) && !Libraries.names?(name.split("::").last.to_s)
    end

    # The names that the modules mixed into one in its body give, or nil and
    # the place that may add others. Ruby runs the hooks of such a module
    # while the body around it loads, where they may give the outer module
    # a hook or a method.
    # @rbs text: Text
    # @rbs seen: Array[String]
    # @rbs itself: bool
    def mixed(text, seen, itself) #: [Array[String]?, String?]
      names = [] #: Array[String]
      text.inner.each do |inner, owner, way, gives, place|
        full = @hierarchy.modules_named(inner, owner)
        return [nil, place] if full.empty?
        full.each do |one|
          more, at = found(one, HOOKS.fetch(way) + GROWING, seen, itself: itself || way == :extend)
          return [nil, at || place] unless more
          names += more if gives
        end
      end
      [names, nil]
    end

    # A text may name the module by the last part of its name alone, so each
    # use of a constant of that name counts.
    # @rbs name: String
    # @rbs hooks: Array[Symbol]
    def text(name, hooks) #: Text
      @texts[[name, hooks]] ||= Text.new.tap do |text|
        leaf = name.split("::").last.to_s
        word = /\b#{Regexp.escape(leaf)}\b/n
        @source.ruby_paths.each do |path|
          next unless @source.text(path).b.match?(word)
          line = @source.tree(path).success? ? read(path, name, hooks, text) : 1
          next unless line
          text.place = "#{path}:#{line}"
          break
        end
      end
    end

    # The first line of the file that may add a hook.
    # @rbs path: String
    # @rbs name: String
    # @rbs hooks: Array[Symbol]
    # @rbs text: Text
    def read(path, name, hooks, text) #: Integer?
      leaf = name.split("::").last.to_s
      lists = [] #: Array[Prism::Node]
      @source.each_visit(path) do |v|
        node = v.node
        line = node.location.start_line
        # `[Class, Module].include?(kind)` only compares what the list holds.
        lists << node.receiver if node.is_a?(Prism::CallNode) && node.receiver.is_a?(Prism::ArrayNode) && READS.include?(node.name)
        next if lists.any? { _1.equal?(node) }
        return line if changed_by?(node, leaf) || spelled?(node, leaf)
        own = own_visit(v, name) or next
        return line unless inside?(own, hooks, text, path)
      end
      nil
    end

    # The visit where the node is in code of the module's own: its body, or
    # a method written on its constant, as `def Shown.label`. A body that
    # the signatures know as another module of the same last name is none.
    # @rbs v: Source::Visit
    # @rbs name: String
    def own_visit(v, name) #: Source::Visit?
      return v if v.owner == "::#{name}"
      leaf = name.split("::").last.to_s
      return v if name != "Module" && v.owner.split("::").last == leaf && !@hierarchy.module_builder(v.owner.delete_prefix("::"))
      outer = v.scopes.first
      return unless outer.is_a?(Prism::DefNode) && named?(outer.receiver, leaf)
      v.with(owner: "::#{constant(outer.receiver)}", singleton: true)
    end

    # Whether the node takes the module's constant for a use that may add
    # a hook, or writes the constant.
    # @rbs node: Prism::Node
    # @rbs leaf: String
    def changed_by?(node, leaf) #: bool
      return true if written(node) == leaf
      return false unless values(node).any? { named?(_1, leaf) }
      case node
      when Prism::ModuleNode, Prism::ClassNode, Prism::WhenNode, Prism::InNode, Prism::DefinedNode, Prism::ConstantPathNode, Prism::ArgumentsNode then false
      # `def Shown.label` is a method of the module's own.
      when Prism::DefNode then EVERY.include?(node.name)
      when Prism::CallNode
        called = sent(node) || node.name
        return false if READS.include?(called)
        return true if arguments(node).any? { named?(_1, leaf) } && !HOOKS.key?(node.name) && node.name != :using
        receiver = constant(node.receiver)
        return false unless receiver && named?(node.receiver, leaf)
        !(receiver == "Module" && node.name == :new) && !@hierarchy.own_singleton?(receiver, called.to_s)
      else true
      end
    end

    # The name of the constant that a node writes. A path written with `=`
    # holds its name in a node below.
    # @rbs node: Prism::Node
    def written(node) #: String?
      case node
      when Prism::ConstantWriteNode, Prism::ConstantOrWriteNode, Prism::ConstantAndWriteNode, Prism::ConstantOperatorWriteNode, Prism::ConstantTargetNode, Prism::ConstantPathTargetNode
        node.name.to_s
      end
    end

    # A string or a symbol may reach the module by its name, as in
    # `const_get(:Shown)`, or hold code that opens it.
    # @rbs node: Prism::Node
    # @rbs leaf: String
    def spelled?(node, leaf) #: bool
      return false unless node.is_a?(Prism::StringNode) || node.is_a?(Prism::SymbolNode)
      # Prose in a message often says Module.
      return false if leaf == "Module"
      text = node.unescaped.to_s.b
      text.match?(/\A(?:::)?(?:[A-Z]\w*::)*#{Regexp.escape(leaf)}\z|\b(?:module|class|def|include|extend|prepend)\b.*\b#{Regexp.escape(leaf)}\b|\b#{Regexp.escape(leaf)}\.\w/n)
    end

    # Whether a node in the module's own body adds no hook.
    # @rbs v: Source::Visit
    # @rbs hooks: Array[Symbol]
    # @rbs text: Text
    # @rbs path: String
    def inside?(v, hooks, text, path) #: bool
      node = v.node
      case node
      when Prism::DefNode then inside_def?(v, node, hooks, text, path)
      when Prism::AliasMethodNode then given?(literal(node.new_name), v, text)
      when Prism::SingletonClassNode then !node.expression.is_a?(Prism::SelfNode) || v.scopes.empty?
      when Prism::CallNode then inside_call?(v, node, hooks, text, path)
      when Prism::ArgumentsNode then true
      else !hands_self?(v, values(node), text, path)
      end
    end

    # @rbs v: Source::Visit
    # @rbs node: Prism::DefNode
    # @rbs hooks: Array[Symbol]
    # @rbs text: Text
    # @rbs path: String
    def inside_def?(v, node, hooks, text, path) #: bool
      mine = node.receiver ? node.receiver.is_a?(Prism::SelfNode) : v.singleton
      if mine && v.scopes.empty? && empty_notice?(node)
        text.empty << node.name
        return true
      end
      # `extend self` runs the hook for it.
      text.on_itself ||= at(node, path) if HOOKS.fetch(:extend).include?(node.name)
      return !hooks.include?(node.name) if node.receiver || v.singleton
      # `extend self`, or another module that extends itself with this one,
      # makes an instance method a hook as well.
      given?(node.name.to_s, v, text)
    end

    # @rbs v: Source::Visit
    # @rbs node: Prism::CallNode
    # @rbs hooks: Array[Symbol]
    # @rbs text: Text
    # @rbs path: String
    def inside_call?(v, node, hooks, text, path) #: bool
      name = node.name
      given = arguments(node)
      itself = node.receiver.nil? || node.receiver.is_a?(Prism::SelfNode)
      if itself && (called = sent(node))
        # `method(:define_method)` hands on what `define_method` may do.
        return false if (NilTexts::MAKES + CHANGES + EVERY).include?(called)
        name = called
      end
      unless itself
        return READS.include?(name) || HOOKS.key?(name) || !hands_self?(v, given, text, path)
      end
      return mixes?(v, node, given, text, path) if HOOKS.key?(name)
      return given.reject { _1.is_a?(Prism::KeywordHashNode) }.all? { given?(literal(_1), v, text) } if READERS.include?(name)
      return given?(literal(given.first), v, text) if DEFINERS.include?(name)
      if CHANGES.include?(name) && !itself?(v)
        text.on_itself ||= at(node, path)
        return true
      end
      return false if CHANGES.include?(name) || hands_self?(v, given, text, path)
      text.extends_itself = true if name == :module_function
      owner = v.owner.delete_prefix("::")
      return true if READS.include?(name) || PLAIN.include?(name) || @hierarchy.own_singleton?(owner, name.to_s) || @hierarchy.kernel?(name.to_s)
      return false if itself?(v)
      text.on_itself ||= at(node, path) unless @hierarchy.instance_member?(owner, name.to_s)
      true
    end

    # The method that a call names by a literal to run it or to hand it on.
    # @rbs node: Prism::CallNode
    def sent(node) #: Symbol?
      literal(arguments(node).first)&.to_sym if SENDS.include?(node.name)
    end

    # @rbs v: Source::Visit
    # @rbs node: Prism::CallNode
    # @rbs given: Array[Prism::Node]
    # @rbs text: Text
    # @rbs path: String
    def mixes?(v, node, given, text, path) #: bool
      return false unless v.scopes.empty?
      given.all? do |argument|
        if argument.is_a?(Prism::SelfNode)
          text.extends_itself = true
          next node.name == :extend && !v.singleton
        end
        inner = constant(argument) or next false
        text.inner << [inner, v.owner, node.name, !v.singleton && node.name != :extend, at(node, path)]
        true
      end
    end

    # Whether self is the module there. A block in the body runs on the
    # module unless what takes it says otherwise.
    # @rbs v: Source::Visit
    def itself?(v) #: bool
      v.singleton || v.scopes.none? { _1.is_a?(Prism::DefNode) }
    end

    # Whether the module itself is among the values. In an instance method
    # self is the module only where the module has the method on itself.
    # @rbs v: Source::Visit
    # @rbs nodes: Array[Prism::Node]
    # @rbs text: Text
    # @rbs path: String
    def hands_self?(v, nodes, text, path) #: bool
      given = nodes.find { _1.is_a?(Prism::SelfNode) } or return false
      return true if itself?(v)
      text.on_itself ||= at(given, path)
      false
    end

    # @rbs node: Prism::Node
    # @rbs path: String
    def at(node, path) #: String
      "#{path}:#{node.location.start_line}"
    end

    # @rbs name: String?
    # @rbs v: Source::Visit
    # @rbs hooks: Array[Symbol]
    # @rbs text: Text
    def given?(name, v, text) #: bool
      return false if name.nil? || EVERY.include?(name.to_sym)
      text.names << name unless v.singleton
      true
    end

    # @rbs node: Prism::DefNode
    def empty_notice?(node) #: bool
      return false unless NOTICES.include?(node.name)
      params = node.parameters&.compact_child_nodes
      return false unless params && params.one? && params.first.is_a?(Prism::RequiredParameterNode)
      body = node.body
      !body || (body.is_a?(Prism::StatementsNode) && body.body.one? && body.body.first.is_a?(Prism::NilNode))
    end

    # The nodes right below one, with the arguments of a `yield` or a
    # `return` in place of the node that holds them.
    # @rbs node: Prism::Node
    def values(node) #: Array[Prism::Node]
      node.compact_child_nodes.flat_map { _1.is_a?(Prism::ArgumentsNode) ? _1.arguments : [_1] }
    end

    # @rbs node: Prism::CallNode
    def arguments(node) #: Array[Prism::Node]
      Array(node.arguments&.arguments)
    end

    # @rbs node: Prism::Node?
    # @rbs leaf: String
    def named?(node, leaf) #: bool
      name = constant(node) or return false
      leaf == "Module" ? name == leaf : name.split("::").last == leaf
    end

    # @rbs node: Prism::Node?
    def literal(node) #: String?
      node.unescaped if node.is_a?(Prism::SymbolNode) || node.is_a?(Prism::StringNode)
    end

    # @rbs node: Prism::Node?
    def constant(node) #: String?
      node.slice.delete_prefix("::") if node.is_a?(Prism::ConstantReadNode) || node.is_a?(Prism::ConstantPathNode)
    end
  end
end
