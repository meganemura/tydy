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
    # @rbs @mixed_in: MixedIn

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
      @mixed_in = MixedIn.new(source, hierarchy)
    end

    # The place of a text that may make nil answer the name at a call in the
    # file, or nil.
    # @rbs name: String
    # @rbs path: String
    def answers(name, path) #: String?
      places(name, path).first
    end

    # @rbs name: String
    # @rbs path: String
    def places(name, path) #: Array[String]
      found.filter_map do |given, file, place|
        place if (given.nil? || given == name || given == "method_missing") && (file == path || !@scripts.include?(file))
      end.uniq
    end

    # A trace callback and exception assertions can expose the original
    # exception without a rescue clause in the project's own code.
    OBSERVERS = %w[TracePoint raised_exception assert_raise assert_raises assert_raise_with_message raise_error raise_exception].freeze #: Array[String]
    EXCEPTION_TEXT = Regexp.union(/\brescue\b|\$(?:!|@|ERROR_)/, *OBSERVERS) #: Regexp

    LOOKUPS = %i[method public_method instance_method public_instance_method].freeze #: Array[Symbol]
    SENDS = %i[send public_send __send__ try try!].freeze #: Array[Symbol]
    DISPATCH_TEXT = /\b(?:#{Regexp.union(*(LOOKUPS + SENDS).map(&:to_s))}|alias_method)(?![[:alnum:]_])/ #: Regexp

    # Nil still raises after a rename, but the exception carries the old
    # selector. A caller can read it even if the callee has no rescue.
    # @rbs path: String
    def exception_reader(path) #: String?
      # The template text is not a Ruby syntax tree. A handler or the
      # current exception there is enough to keep the refusal.
      possible_template = nil #: String?
      @source.template_paths.each do |file|
        # Without a Ruby tree we cannot decode an escaped selector.
        text = @source.text(file)
        return file if text.match?(EXCEPTION_TEXT)
        possible_template ||= file if text.match?(DISPATCH_TEXT) || text.include?("\\")
      end
      @source.ruby_paths.each do |file|
        # A quoted selector can spell an observer with escape sequences.
        text = @source.text(file)
        next unless text.match?(EXCEPTION_TEXT) || text.match?(DISPATCH_TEXT) || text.include?("\\")
        next if file != path && @scripts.include?(file)
        @source.each_visit(file) do |visit|
          node = visit.node
          case node
          when Prism::ConstantReadNode, Prism::ConstantPathNode
            next unless node.name == :TracePoint
          when Prism::AliasMethodNode
            old = node.old_name
            next if old.is_a?(Prism::SymbolNode) && !DISPATCH_TEXT.match?(old.unescaped) && !OBSERVERS.include?(old.unescaped)
          when Prism::CallNode
            unless OBSERVERS.include?(node.name.to_s)
              # A computed selector can invoke an assertion with a block,
              # read a trace event without arguments, or fetch a Method.
              args = Array(node.arguments&.arguments)
              next unless node.name == :alias_method || LOOKUPS.include?(node.name) ||
                (SENDS.include?(node.name) && (node.block || args.size <= 1 || args.any? { _1.is_a?(Prism::SplatNode) }))
              selector = node.name == :alias_method ? args[1] : args.first
              next if (selector.is_a?(Prism::StringNode) || selector.is_a?(Prism::SymbolNode)) &&
                !OBSERVERS.include?(selector.unescaped) && !DISPATCH_TEXT.match?(selector.unescaped)
            end
          when Prism::SymbolNode, Prism::StringNode
            next unless OBSERVERS.include?(node.unescaped)
          when Prism::RescueNode
            # Even a handler in another file can pass the exception on.
            # Its class list can include aliases, splats or expressions.
            next unless node.reference
          when Prism::GlobalVariableReadNode
            next unless %w[$! $@ $ERROR_INFO $ERROR_POSITION].include?(node.name.to_s)
          else
            next
          end
          return "#{file}:#{node.location.start_line}"
        end
      end
      # Prefer an actual observer over an unrelated escape in markup.
      possible_template
    end

    private

    # Each method that a text gives nil, with its file and place. The name is nil
    # where the text may give any.
    def found #: Array[[String?, String, String]]
      @found ||= @source.ruby_paths.flat_map do |path|
        found = [] #: Array[[String?, String, String]]
        next found unless @source.text(path).match?(/\b(?:NilClass|Object|Kernel|nil|include|extend|prepend)\b|^\s*def\b/)
        rows = [] #: Array[[String?, Integer | String]]
        @source.each_visit(path) { |v| read(v, rows) }
        rows.each { |name, at| found << [name, path, at.is_a?(String) ? at : "#{path}:#{at}"] }
        found
      end
    end

    # @rbs v: Source::Visit
    # @rbs rows: Array[[String?, Integer | String]]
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
    # @rbs rows: Array[[String?, Integer | String]]
    def read_call(v, node, rows) #: void
      receiver = node.receiver
      line = node.location.start_line
      arguments = Array(node.arguments&.arguments)
      return if READS.include?(node.name)
      on_nil = receiver.is_a?(Prism::NilNode) || nil_class?(receiver)
      # `include Quiet` at the top of a file mixes it into Object, and in a
      # block there, as of `describe`, into what runs the block.
      on_ancestor = receiver.nil? ? ANCESTORS.include?(v.owner) && (v.scopes.empty? || v.owner != "::Object") && !v.singleton : ancestor?(receiver)
      if (on_nil || on_ancestor) && MixedIn::HOOKS.key?(node.name)
        # Extending a class gives the class methods, and at the top of a file
        # the main object, never nil.
        return if node.name == :extend && !receiver.is_a?(Prism::NilNode)
        arguments.each { mixed(v, _1, node.name, line, rows) }
      elsif (on_nil || on_ancestor) && MAKES.include?(node.name)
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
      when :class_eval, :class_exec, :module_eval, :module_exec, :instance_eval, :instance_exec, :singleton_class, :refine, :send, :public_send, :__send__ then [nil]
      when :define_method, :define_singleton_method, :alias_method then [literal(arguments.first)]
      else arguments.reject { _1.is_a?(Prism::KeywordHashNode) }.map { literal(_1) }
      end
    end

    # The names that a module mixed into nil gives it, or nil for any name
    # where no signature declares the module or a hook may add others. A
    # script of an old Rails app starts with `include FileUtils`, so a module
    # that any name could come from would take the answer away from every call.
    # @rbs v: Source::Visit
    # @rbs node: Prism::Node
    # @rbs way: Symbol
    # @rbs line: Integer
    # @rbs rows: Array[[String?, Integer | String]]
    def mixed(v, node, way, line, rows) #: void
      name = constant(node)
      if name
        # `::Shown` names the one at the top, wherever it is written.
        top = node.is_a?(Prism::ConstantPathNode) && node.slice.start_with?("::")
        found = [*@hierarchy.modules_named(name, top ? "" : v.owner), name].uniq.map { @mixed_in.names(_1, way) }
        names, place = found.find { !_1.first } || [found.flat_map { _1.first || [] }.uniq, nil]
      end
      (names || [nil]).each { rows << [_1, place || line] }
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
