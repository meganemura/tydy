# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # The methods the project's Ruby gives one object, or a class by a name
  # made at run time: `def card.fee`, `class << card`,
  # `card.define_singleton_method(:fee)`, `card.extend(Extra)`, and
  # `alias_method` or `define_method` with a computed name. The type
  # checker reads a call on such an object as a call of its class's method,
  # so a rename would leave the object's own method behind and nothing
  # would report it. It says no only where the receiver is shown to be no
  # object of the family.
  class ObjectMethods
    # @rbs @source: Source
    # @rbs @hierarchy: Hierarchy
    # @rbs @names: RunTimeName
    # @rbs @family: Array[String]
    # @rbs @owners: Array[String]
    # @rbs @receivers: Array[String]
    # @rbs @mixin_hosts: Set[String]?
    # @rbs @evaluated_in: Hash[Prism::Node, String]
    # @rbs @target: Target
    # @rbs @old: Array[String]
    # @rbs @new_name: String
    # @rbs @defined: Hash[String, Array[String]]?

    # What was found: a blocker, or an assumption when there is no fix.
    Found = Data.define(
      :line, #: Integer
      :reason, #: String
      :fix #: String?
    )

    # The calls that define a method by the name they are given first.
    DEFINERS = %i[define_method define_singleton_method alias_method attr_reader attr_writer attr_accessor].freeze #: Array[Symbol]

    DIRECT = "rename the object's method by hand first, or give the object a class of its own" #: String

    # @rbs source: Source
    # @rbs hierarchy: Hierarchy
    # @rbs names: RunTimeName
    # @rbs receivers: Array[String]
    # @rbs family: Array[String]
    # @rbs target: Target
    # @rbs new_name: String
    def initialize(source, hierarchy, names, receivers:, family:, target:, new_name:) #: void
      @source = source
      @hierarchy = hierarchy
      @names = names
      @receivers = receivers
      @evaluated_in = {}
      @family = family
      @target = target
      @owners = family.map { _1.delete_suffix(target.separator + target.name) }
      @old = [target.name]
      @new_name = new_name
    end

    # @rbs path: String
    # @rbs v: Source::Visit
    def find(path, v) #: Array[Found]
      case (n = v.node)
      when Prism::DefNode
        name = n.name.to_s
        return taken(v) unless n.receiver
        return [] unless spelled?(name) && may_be_ours?(path, v, n.receiver)
        [Found.new(line: n.location.start_line, reason: "def #{n.receiver.slice}.#{name} gives one object a #{name} of its own", fix: DIRECT)]
      when Prism::SingletonClassNode then opened(path, v, n)
      when Prism::CallNode then taken(v) + called(path, v, n) + evaluated(path, v, n)
      when Prism::AliasMethodNode then taken(v)
      else []
      end
    end

    private

    # @rbs name: String
    def spelled?(name) #: bool
      @old.include?(name) || name == @new_name
    end

    # @rbs path: String
    # @rbs v: Source::Visit
    # @rbs n: Prism::SingletonClassNode
    def opened(path, v, n) #: Array[Found]
      body = n.body
      return [] unless body.is_a?(Prism::StatementsNode) && may_be_ours?(path, v, n.expression)
      body.body.flat_map { defined_by(_1) }.select { |name, _| spelled?(name) }.map do |name, line|
        Found.new(line: line, reason: "class << #{n.expression.slice} gives one object a #{name} of its own", fix: DIRECT)
      end
    end

    # A statement of a class related to the family that defines the new
    # name where no RBS says so. When the RBS declares it, the rename has
    # refused the name before it reads the Ruby.
    # @rbs v: Source::Visit
    def taken(v) #: Array[Found]
      return [] unless v.scopes.empty? && in_family?(v) && v.singleton == (@target.kind == :singleton)
      defined_by(v.node).select { |name, _| name == @new_name && !@hierarchy.answers?(v.owner, @target.kind, name) }.map do |name, line|
        Found.new(line: line, reason: "#{v.owner}#{@target.separator}#{name} already exists in Ruby", fix: "choose another name")
      end
    end

    # The calls that run a block as the body of a class.
    CLASS_BODIES = %i[class_eval class_exec module_eval module_exec].freeze #: Array[Symbol]

    # Defs in a block that runs as the body of another class, or of one
    # object: `card.singleton_class.class_eval { def fee = 9 }`.
    # @rbs path: String
    # @rbs v: Source::Visit
    # @rbs n: Prism::CallNode
    def evaluated(path, v, n) #: Array[Found]
      receiver = n.receiver or return []
      block = n.block
      body = block.is_a?(Prism::BlockNode) ? block.body : nil
      # The lexical owner of a def here need not be the class it changes.
      # An anonymous subclass can override the old name or capture the new one.
      if body && ((n.name == :new && %w[Class Module Struct].include?(receiver.slice.delete_prefix("::"))) ||
          (n.name == :define && receiver.slice.delete_prefix("::") == "Data"))
        definition = body.breadth_first_search { |node| node.is_a?(Prism::DefNode) && spelled?(node.name.to_s) }
        return [] unless definition.is_a?(Prism::DefNode)
        return [Found.new(line: definition.location.start_line, reason: "#{receiver.slice}.#{n.name} defines #{definition.name} inside its block",
          fix: "give the class or module a name and declare the method in RBS, or rename it by hand")]
      end
      statements = body.is_a?(Prism::StatementsNode) ? body.body : [] #: Array[Prism::Node]
      opened = receiver.is_a?(Prism::CallNode) && receiver.name == :singleton_class ? receiver.receiver : nil
      if opened && n.name == :define_method
        first = Array(n.arguments&.arguments).first or return []
        defined = [[word(first).to_s, n.location.start_line]] #: Array[[String, Integer]]
      elsif opened && CLASS_BODIES.include?(n.name) || %i[instance_eval instance_exec].include?(n.name)
        defined = statements.flat_map { defined_by(_1) }
      elsif CLASS_BODIES.include?(n.name)
        defined = statements.flat_map { defined_by(_1) }.select { |name, _| name == @new_name }
        mod = module_name(v, receiver)
        return [] if mod && !related?(mod, @target.kind == :singleton)
        return defined.select { !mod || !@hierarchy.answers?(mod, @target.kind, @new_name) }.map do |name, line|
          Found.new(line: line, reason: "#{receiver.slice}.#{n.name} defines #{name} in a class", fix: "choose another name")
        end
      else
        return []
      end
      return [] unless (hit = defined.find { |name, _| spelled?(name) }) && may_be_ours?(path, v, opened || receiver)
      [Found.new(line: hit[1], reason: "#{receiver.slice}.#{n.name} gives one object a #{hit[0]} of its own", fix: DIRECT)]
    end

    # The names a statement of a class body defines, with their lines.
    # @rbs n: Prism::Node
    def defined_by(n) #: Array[[String, Integer]]
      line = n.location.start_line
      case n
      when Prism::DefNode then n.receiver ? [] : [[n.name.to_s, line]]
      when Prism::AliasMethodNode
        name = n.new_name
        name.is_a?(Prism::SymbolNode) ? [[name.unescaped, line]] : []
      when Prism::CallNode
        args = Array(n.arguments&.arguments)
        words = args.filter_map { word(_1) }
        case n.name
        when :attr_reader then words.map { [_1, line] }
        when :attr_writer then words.map { ["#{_1}=", line] }
        when :attr_accessor then words.flat_map { [_1, "#{_1}="] }.map { [_1, line] }
        when :define_method, :alias_method then words.first(1).map { [_1, line] }
        when :private, :protected, :public then args.flat_map { defined_by(_1) }
        when :delegate then delegated(args).map { [_1, line] }
        else []
        end
      else []
      end
    end

    # The names `delegate :fresh, to: :items, prefix: true` defines.
    # @rbs args: Array[Prism::Node]
    def delegated(args) #: Array[String]
      options = args.last
      return [] unless options.is_a?(Prism::KeywordHashNode)
      given = {} #: Hash[String, Prism::Node]
      options.elements.each { |e| given[word(e.key).to_s] = e.value if e.is_a?(Prism::AssocNode) }
      prefix = given["prefix"]
      from = prefix.is_a?(Prism::TrueNode) ? given["to"] : prefix
      lead = from && word(from)
      args.filter_map { word(_1) }.map { lead ? "#{lead}_#{_1}" : _1 }
    end

    # @rbs path: String
    # @rbs v: Source::Visit
    # @rbs n: Prism::CallNode
    def called(path, v, n) #: Array[Found]
      return mixed_in(v, n) if @target.kind == :instance && (n.name == :include || n.name == :prepend)
      return [] unless n.name == :define_singleton_method || n.name == :extend || DEFINERS.include?(n.name)
      line = n.location.start_line
      args = Array(n.arguments&.arguments)
      first = args.first or return []
      if n.name == :define_singleton_method
        return [] unless call_may_reach?(path, v, n)
        name = word(first)
        return [Found.new(line: line, reason: "define_singleton_method(#{first.slice}) gives one object a #{name} of its own", fix: DIRECT)] if name && spelled?(name)
        return [Found.new(line: line, reason: "define_singleton_method(#{first.slice}) defines a name made at run time", fix: nil)] if computed?(path, v, first)
      elsif n.name == :extend && @target.kind == :instance && one_object?(v, n)
        return extended(path, v, n, args)
      elsif DEFINERS.include?(n.name) && n.receiver.nil? && in_family?(v)
        if n.name == :alias_method && (old = args[1]) && computed?(path, v, old)
          return [Found.new(line: line, reason: "alias_method #{args.map(&:slice).join(", ")} copies a method whose name is made at run time", fix: "write the name as a symbol")]
        end
        defining = %i[alias_method define_method].include?(n.name) ? [first] : args
        made = defining.find { computed?(path, v, _1) }
        return [Found.new(line: line, reason: "#{n.name} #{made.slice} defines a name made at run time", fix: nil)] if made
      end
      []
    end

    # @rbs path: String
    # @rbs v: Source::Visit
    # @rbs n: Prism::CallNode
    # @rbs args: Array[Prism::Node]
    def extended(path, v, n, args) #: Array[Found]
      line = n.location.start_line
      args.filter_map do |a|
        mod = module_name(v, a)
        if mod
          name = answered(mod)
          next unless name && call_may_reach?(path, v, n)
          Found.new(line: line, reason: "extend(#{a.slice}) gives one object the #{name} of #{mod}", fix: "rename #{mod}##{name} first, or give the object a class that includes #{mod}")
        elsif !a.is_a?(Prism::SelfNode) && @names.receivers(path, v, n)&.any? { |type, singleton| related?(type, singleton) }
          Found.new(line: line, reason: "extend(#{a.slice}) gives one object the methods of a module the source does not name", fix: nil)
        end
      end
    end

    # An expression such as a local holding a class can name any receiver.
    UNKNOWN_HOST = "an unknown class" #: String

    # A class_eval block changes self but keeps the lexical nesting of
    # the constants in the argument to include.
    # @rbs v: Source::Visit
    # @rbs n: Prism::CallNode
    def mixin_host(v, n) #: String
      receiver = n.receiver
      return module_name(v, receiver) || UNKNOWN_HOST if receiver && !receiver.is_a?(Prism::SelfNode)
      if (scope = v.scopes.last)
        return @evaluated_in[scope] if @evaluated_in.key?(scope)
        # Any helper can run a block or lambda with instance_exec.
        return UNKNOWN_HOST
      end
      v.singleton ? UNKNOWN_HOST : v.owner
    end

    # A Ruby include may be absent from the RBS, even inside another
    # included module. Follow both kinds of edge, in any file order.
    def mixin_hosts #: Set[String]
      @mixin_hosts ||= begin
        edges = Hash.new { |h, k| h[k] = [] } #: Hash[String, Array[String]]
        @source.ruby_paths.each do |path|
          @source.marks(path).each do |v|
            n = v.node
            next unless n.is_a?(Prism::CallNode)
            if CLASS_BODIES.include?(n.name) && (body = n.block).is_a?(Prism::BlockNode) && (receiver = n.receiver)
              @evaluated_in[body] = module_name(v, receiver) || UNKNOWN_HOST
            end
            next unless n.name == :include || n.name == :prepend
            owner = mixin_host(v, n)
            Array(n.arguments&.arguments).each do |arg|
              mod = module_name(v, arg) or next
              edges[owner] << mod
            end
          end
        end
        seen = Set.new #: Set[String]
        pending = [*@receivers, UNKNOWN_HOST]
        while (owner = pending.pop)
          next unless seen.add?(owner)
          pending.concat(edges.fetch(owner, []))
          next if owner == UNKNOWN_HOST
          ancestors = @hierarchy.ancestors(owner, :instance)
          last = ancestors.rindex { @owners.include?(_1) }
          pending.concat(last ? ancestors.take(last) : ancestors)
        end
        seen
      end
    end

    # A check after the write sees only the parent type at the call site.
    # @rbs v: Source::Visit
    # @rbs n: Prism::CallNode
    def mixed_in(v, n) #: Array[Found]
      hosts = mixin_hosts
      owner = mixin_host(v, n)
      return [] unless hosts.include?(owner)
      Array(n.arguments&.arguments).filter_map do |arg|
        next if arg.is_a?(Prism::StringNode) || arg.is_a?(Prism::SymbolNode)
        mod = module_name(v, arg)
        unless mod
          next Found.new(line: n.location.start_line, reason: "#{n.name} #{arg.slice} may change which method #{owner} answers",
            fix: "name the module and declare it in RBS")
        end
        name = answered(mod) or next
        next if @receivers.include?(owner) && @hierarchy.under?(owner, mod) && @hierarchy.answers?(mod, :instance, name)
        Found.new(line: n.location.start_line, reason: "#{n.name} #{arg.slice} gives #{owner} the #{name} of #{mod} outside its RBS lookup",
          fix: "declare the mixin and its methods in RBS, or rename by hand")
      end
    end

    # The name the module gives an object it extends that hides the family's
    # method, or nil. Its own method may be one of the family, which is
    # renamed with it.
    # @rbs mod: String
    def answered(mod) #: String?
      return @new_name if answers?(mod, @new_name)
      return unless answers?(mod, @target.name)
      reached = @hierarchy.reached(mod, @target.name)
      @target.name unless reached && @family.include?(reached)
    end

    # @rbs mod: String
    # @rbs name: String
    def answers?(mod, name) #: bool
      return true if written(mod).include?(name)
      reached = @hierarchy.reached(mod, name) or return false
      # Every module answers what any object answers.
      !%w[::Object ::Kernel ::BasicObject].include?(reached.split("#").first)
    end

    # The instance methods the project's Ruby writes in a module, which its
    # RBS may leave out.
    # @rbs mod: String
    def written(mod) #: Array[String]
      found = @defined ||= begin
        all = {} #: Hash[String, Array[String]]
        @source.ruby_paths.each do |path|
          @source.each_visit(path) do |v|
            next if v.singleton || !v.scopes.empty?
            defined_by(v.node).each { |name, _| (all[v.owner] ||= []) << name }
          end
        end
        all
      end
      found[mod] || []
    end

    # Whether the call's receiver is an object, not the class whose body
    # the call is written in.
    # @rbs v: Source::Visit
    # @rbs n: Prism::CallNode
    def one_object?(v, n) #: bool
      return true unless n.receiver.nil? || n.receiver.is_a?(Prism::SelfNode)
      !v.singleton && v.scopes.any? { _1.is_a?(Prism::DefNode) }
    end

    # @rbs path: String
    # @rbs v: Source::Visit
    # @rbs n: Prism::CallNode
    def call_may_reach?(path, v, n) #: bool
      receiver = n.receiver
      return own?(v) if receiver.nil? || receiver.is_a?(Prism::SelfNode)
      types = @names.receivers(path, v, n)
      return types.any? { |name, singleton| related?(name, singleton) } if types
      may_be_ours?(path, v, receiver)
    end

    # Whether the object an expression gives may be one of the family's.
    # @rbs path: String
    # @rbs v: Source::Visit
    # @rbs receiver: Prism::Node
    def may_be_ours?(path, v, receiver) #: bool
      return v.scopes.any? { _1.is_a?(Prism::DefNode) } && own?(v) if receiver.is_a?(Prism::SelfNode)
      name = module_name(v, receiver)
      name.nil? || related?(name, true)
    end

    # Self is the class in its body and an object in a def.
    # @rbs v: Source::Visit
    def own?(v) #: bool
      related?(v.owner, v.singleton || v.scopes.none? { _1.is_a?(Prism::DefNode) })
    end

    # Whether a class body the visit is in is a class of the family.
    # @rbs v: Source::Visit
    def in_family?(v) #: bool
      v.scopes.none? { _1.is_a?(Prism::DefNode) } && related?(v.owner, v.singleton) && v.owner != "::Object"
    end

    # @rbs name: String
    # @rbs singleton: bool
    def related?(name, singleton) #: bool
      @names.related?(name, singleton, @owners, @target.kind)
    end

    # @rbs node: Prism::Node
    def word(node) #: String?
      node.unescaped if node.is_a?(Prism::SymbolNode) || node.is_a?(Prism::StringNode)
    end

    # @rbs path: String
    # @rbs v: Source::Visit
    # @rbs node: Prism::Node
    def computed?(path, v, node) #: bool
      return false if word(node)
      patterns = @names.values(path, v, node) or return true
      [*@old, @new_name].any? { |name| patterns.any? { _1.match?(name) } }
    end

    # The class or module a constant names in the nesting it is read in, or
    # nil for any other expression, or for a constant that holds an object.
    # @rbs v: Source::Visit
    # @rbs node: Prism::Node
    def module_name(v, node) #: String?
      return unless node.is_a?(Prism::ConstantReadNode) || node.is_a?(Prism::ConstantPathNode)
      name = node.slice
      nesting = v.owner.split("::").reject(&:empty?)
      nesting = nesting.first(0) if name.start_with?("::")
      name = name.delete_prefix("::")
      nesting.size.downto(0) do |size|
        full = "::#{[*nesting.first(size), name].join("::")}"
        return full if @hierarchy.known?(full)
      end
      nil
    end
  end
end
