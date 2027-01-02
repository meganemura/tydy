# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # The methods that the project's Ruby gives a class in a way that neither
  # its RBS nor a def in its body shows: `Page.define_method(:label)`,
  # `Page.include(Late)`, `class Page < Struct.new(:label)`, a string that
  # runs as its body, a delegator, a body opened under another constant. The
  # checker reads a call on such an object as if the class had its RBS alone,
  # so the class may answer the old name or the new one and nothing would
  # report it.
  #
  # A module counts by its uses. One that the project writes with such a name
  # may be put on any object by a use that the RBS does not hold, so each use
  # that is not known to put it on none refuses. It reads the project's text
  # and no library's.
  class GivenMethods
    # @rbs @source: Source
    # @rbs @hierarchy: Hierarchy
    # @rbs @names: RunTimeName
    # @rbs @evaluated: ReplacedBodies
    # @rbs @owners: Array[String]
    # @rbs @lacking: Array[String]
    # @rbs @target: Target
    # @rbs @new_name: String
    # @rbs @delegates: Array[Delegations::Line]
    # @rbs @unread_ruby: bool?
    # @rbs @written: Hash[Symbol, bool]

    # A place that gives some object a method. The names are the ones that
    # its text shows, and `computed` holds each argument that shows none.
    Given = Data.define(
      :path, #: String
      :visit, #: Source::Visit
      :node, #: Prism::Node
      :receiver, #: Prism::Node?
      :singleton, #: bool
      :names, #: Array[String]
      :computed #: Array[Prism::Node]
    )
    # A place that names a module, with the call that mixes it in, if one does.
    Use = Data.define(
      :path, #: String
      :visit, #: Source::Visit
      :node, #: Prism::Node
      :mixer #: Prism::CallNode?
    )
    # What the project's texts hold, whatever is renamed.
    Sites = Data.define(
      :given, #: Array[Given]
      :delegators, #: Array[Given]
      :defs, #: Hash[String, Array[[String, Source::Visit]]]
      :uses, #: Hash[String, Array[Use]]
      :spelled, #: Hash[String, Array[[String, Integer]]]
      :modules, #: Hash[String, Array[String]]
      :aliases, #: Set[String]
      :unnamed #: Array[Use]
    )

    SENDS = %i[send public_send __send__].freeze #: Array[Symbol]
    MIXERS = ReplacedBodies::MIXERS.map(&:to_sym).freeze #: Array[Symbol]
    EVALUATORS = ReplacedBodies::EVALUATORS.map(&:to_sym).freeze #: Array[Symbol]
    # Each runs its block as the body of its receiver.
    OPENERS = %i[class_eval module_eval class_exec module_exec].freeze #: Array[Symbol]
    CAPTURES = ReplacedBodies::CAPTURES.map(&:to_sym).freeze #: Array[Symbol]
    # Each runs the method object it is asked of.
    CALLS = %i[call === [] yield].freeze #: Array[Symbol]
    MAKERS = %i[define_method redefine_method alias_method attr attr_reader attr_writer attr_accessor delegate instance_delegate
      def_delegator def_instance_delegator def_delegators def_instance_delegators delegate_missing_to].freeze #: Array[Symbol]
    # Each makes a method that calls one of the same name, or of a name given
    # beside it, on another object.
    DELEGATORS = %i[delegate instance_delegate single_delegate def_delegator def_instance_delegator def_single_delegator
      def_delegators def_instance_delegators def_single_delegators].freeze #: Array[Symbol]
    # Each puts what it is given into a list or a hash.
    GROWS = %i[<< push append unshift prepend insert concat replace []= store merge! update].freeze #: Array[Symbol]
    # Each gives back the list or the hash that it ran on.
    GIVES_ITSELF = %i[<< push append unshift prepend insert concat replace merge! update each each_with_index each_key each_pair freeze tap itself].freeze #: Array[Symbol]
    # Each leaves a list as it is, and gives nobody a way to change it but
    # the block, which gets one element.
    LOOKS = %i[each each_with_index each_key each_pair map flat_map filter_map select reject include? any? all? none? size length count empty? first last
      fetch [] join inspect to_s to_set sort sum dup index == hash].freeze #: Array[Symbol]
    # Each makes a new list of two and leaves both as they are, unless the
    # project writes a method of the name.
    COMBINES = %i[+ - | &].freeze #: Array[Symbol]
    # Each asks whether a value is of a module, and puts it nowhere.
    QUESTIONS = %i[is_a? kind_of? instance_of? include? == != < <= > >= === raise rescue_from assert_kind_of assert_instance_of assert_includes
      assert_respond_to assert_raises assert_equal].freeze #: Array[Symbol]
    # Each holds any class, or stands above every class.
    ANY = %w[::Class ::Module ::Object ::Kernel ::BasicObject].freeze #: Array[String]
    # Each gives the module, or its text, to nobody.
    READS = %i[name to_s inspect new instance_methods public_instance_methods method_defined? instance_method_names === == != < <= > >= hash].freeze #: Array[Symbol]

    # @rbs source: Source
    def self.sites(source) #: Sites
      found = Sites.new(given: [], delegators: [], defs: {}, uses: {}, spelled: {}, modules: {}, aliases: Set.new, unnamed: [])
      scripts = OwnScripts.new(source)
      source.ruby_paths.each { |path| read(source, path, found) unless scripts.include?(path) }
      found
    end

    # @rbs source: Source
    # @rbs path: String
    # @rbs found: Sites
    def self.read(source, path, found) #: void
      harmless = Set.new.compare_by_identity #: Set[Prism::Node]
      blocks = Hash.new.compare_by_identity #: Hash[Prism::Node?, Prism::CallNode]
      mixed = Hash.new.compare_by_identity #: Hash[Prism::Node, Prism::CallNode]
      source.each_visit(path) do |v|
        case (n = v.node)
        when Prism::DefNode
          if v.scopes.empty?
            (found.defs[n.name.to_s] ||= []) << [path, v] if n.receiver.nil?
          elsif n.receiver.nil? || n.receiver.is_a?(Prism::SelfNode)
            # What runs the block or the def around it says which class gets
            # the method, as `class_eval { def label = 1 }` in a macro.
            runner = blocks[v.scopes.last] if n.receiver.nil?
            found.given << Given.new(path:, visit: v, node: runner || n, receiver: runner&.receiver, singleton: v.singleton, names: [n.name.to_s], computed: [])
          end
        when Prism::ModuleNode
          found.modules[qualified(v, n.constant_path)] ||= []
        when Prism::AliasMethodNode
          name = n.new_name
          found.given << Given.new(path:, visit: v, node: n, receiver: nil, singleton: v.singleton, names: name.is_a?(Prism::SymbolNode) ? [name.unescaped] : [], computed: name.is_a?(Prism::SymbolNode) ? [] : [name])
          # A line by the other name makes methods that no text shows.
          found.delegators << Given.new(path:, visit: v, node: n, receiver: nil, singleton: false, names: [], computed: [n]) if DELEGATORS.include?(word(n.old_name).to_s.to_sym)
        when Prism::ClassNode then member_class(path, v, n.superclass, n.constant_path, found)
        when Prism::ConstantWriteNode
          found.aliases << n.name.to_s unless made?(n.value)
          member_class(path, v, n.value, nil, found, name: n.name.to_s)
        when Prism::ConstantPathWriteNode then found.aliases << n.target.name.to_s unless made?(n.value)
        when Prism::CallNode
          operation, args = dispatched(n)
          blocks[n.block] = n if n.block && OPENERS.include?(n.name)
          found.aliases << word(args.first).to_s if operation == :const_set && word(args.first)
          harmless.merge(args) if QUESTIONS.include?(operation)
          args.each { mixed[_1] = n } if MIXERS.include?(operation)
          unnamed = args.find { !constant?(_1) } if MIXERS.include?(operation)
          found.unnamed << Use.new(path:, visit: v, node: unnamed, mixer: n) if unnamed
          harmless << n.receiver if n.receiver && reads?(n, source)
          given = given(source, path, v, n, operation, args)
          found.given << given if given
          delegator = delegator(source, path, v, n, operation, args)
          found.delegators << delegator if delegator
        when Prism::WhenNode then harmless.merge(n.conditions)
        when Prism::RescueNode then harmless.merge(n.exceptions)
        when Prism::InNode then harmless << n.pattern
        when Prism::ConstantPathNode, Prism::ConstantReadNode
          # The front of a longer name hands nothing on.
          harmless << n.parent if n.is_a?(Prism::ConstantPathNode) && n.parent
          (found.uses[n.name.to_s] ||= []) << Use.new(path:, visit: v, node: n, mixer: mixed[n]) unless harmless.include?(n)
        when Prism::SymbolNode, Prism::StringNode
          last = n.unescaped.scrub[/\A(?:::)?(?:[A-Z]\w*::)*([A-Z]\w*)\z/, 1]
          (found.spelled[last] ||= []) << [path, n.location.start_line] if last
        end
      end
    end

    # The operation that a call runs, and its arguments, through a send of a
    # name written there, or a method object made on the spot.
    # @rbs node: Prism::CallNode
    def self.dispatched(node) #: [Symbol, Array[Prism::Node]]
      inner = subject(node)
      operation = inner.equal?(node) ? node.name : word(inner.arguments&.arguments&.first).to_s.to_sym
      args = Array(node.arguments&.arguments)
      while SENDS.include?(operation) && (name = word(args.first))
        operation = name.to_sym
        args = args.drop(1)
      end
      [operation, args]
    end

    # The call whose receiver gets the method: the one that makes the method
    # object in `Page.method(:define_method).call(:label)`, else the call.
    # @rbs node: Prism::CallNode
    def self.subject(node) #: Prism::CallNode
      made = node.receiver
      return node unless CALLS.include?(node.name) && made.is_a?(Prism::CallNode)
      CAPTURES.include?(made.name) && word(made.arguments&.arguments&.first) ? made : node
    end

    # Whether the call reads a string as code that may open any class.
    # @rbs node: Prism::CallNode
    # @rbs operation: Symbol
    def self.sequence?(node, operation) #: bool
      operation.match?(/\A(?:new|compile)/) && node.receiver&.slice.to_s.end_with?("InstructionSequence")
    end

    # @rbs node: Prism::Node
    def self.constant?(node) = node.is_a?(Prism::ConstantReadNode) || node.is_a?(Prism::ConstantPathNode) #: bool

    # @rbs node: Prism::Node?
    def self.word(node) #: String?
      node.unescaped if node.is_a?(Prism::SymbolNode) || node.is_a?(Prism::StringNode)
    end

    # Whether a call on a module only asks it, or runs a method of its own.
    # @rbs node: Prism::CallNode
    # @rbs source: Source
    def self.reads?(node, source) #: bool
      return true if READS.include?(node.name)
      operation, = dispatched(node)
      return false if (MIXERS + EVALUATORS + MAKERS + SENDS).include?(operation)
      !Module.method_defined?(operation) && !Module.private_method_defined?(operation) && !%i[yield_self redefine_method].include?(operation)
    end

    # Whether the value of a constant is a class or module of its own.
    # @rbs value: Prism::Node
    def self.made?(value) #: bool
      return !(value.is_a?(Prism::ConstantReadNode) || value.is_a?(Prism::ConstantPathNode) || value.is_a?(Prism::SelfNode)) unless value.is_a?(Prism::CallNode)
      %w[Class Module Struct Data].include?(value.receiver&.slice.to_s.delete_prefix("::"))
    end

    # @rbs v: Source::Visit
    # @rbs node: Prism::Node
    def self.qualified(v, node) #: String
      name = node.slice
      name.start_with?("::") || v.owner == "::Object" ? "::#{name.delete_prefix("::")}" : "#{v.owner}::#{name}"
    end

    # `class Page < Struct.new(:label)` and `Page = Struct.new(:label)`.
    # @rbs path: String
    # @rbs v: Source::Visit
    # @rbs value: Prism::Node?
    # @rbs constant: Prism::Node?
    # @rbs found: Sites
    # @rbs name: String?
    def self.member_class(path, v, value, constant, found, name: nil) #: void
      return unless value.is_a?(Prism::CallNode) && %i[new define].include?(value.name) && %w[Struct Data].include?(value.receiver&.slice.to_s.delete_prefix("::"))
      args = Array(value.arguments&.arguments).reject { _1.is_a?(Prism::KeywordHashNode) }
      names = args.filter_map { word(_1) }.flat_map { [_1, "#{_1}="] }
      owner = constant ? qualified(v, constant) : "#{v.owner.delete_suffix("::Object")}::#{name}"
      inside = v.with(owner: owner, singleton: false, scopes: [])
      found.given << Given.new(path:, visit: inside, node: value, receiver: nil, singleton: false, names: names, computed: args.reject { word(_1) })
    end

    # @rbs source: Source
    # @rbs path: String
    # @rbs v: Source::Visit
    # @rbs n: Prism::CallNode
    # @rbs operation: Symbol
    # @rbs args: Array[Prism::Node]
    def self.given(source, path, v, n, operation, args) #: Given?
      receiver = subject(n).receiver
      if EVALUATORS.include?(operation) || sequence?(n, operation)
        return if args.empty?
        names = coded(args.fetch(0))
        return Given.new(path:, visit: v, node: n, receiver:, singleton: v.singleton, names: names || [], computed: names ? [] : args.take(1))
      end
      # A method object kept for later takes names that no text shows here.
      kept = CAPTURES.include?(operation) && (MAKERS + EVALUATORS).include?(word(args.first).to_s.to_sym)
      return Given.new(path:, visit: v, node: n, receiver:, singleton: v.singleton, names: [], computed: [n]) if kept
      return unless MAKERS.include?(operation)
      return Given.new(path:, visit: v, node: n, receiver:, singleton: v.singleton, names: ["method_missing"], computed: []) if operation == :delegate_missing_to
      asked, prefix = named_by(operation, args)
      shown, rest = asked.partition { word(_1) }
      # A loop over a list written there shows the names that it may take.
      listed = rest.flat_map { source.dispatch_values(path, _1) }.filter_map { word(_1) }
      names = (shown.filter_map { word(_1) } + listed).flat_map { spelled(operation, "#{prefix}#{_1}") }
      Given.new(path:, visit: v, node: n, receiver:, singleton: v.singleton, names: names.uniq, computed: rest)
    end

    # A line that makes methods which call others by their names, with the
    # names that it calls. A symbol that stands in a `delegate` itself is left
    # out, since a rename reads it where it stands.
    # @rbs source: Source
    # @rbs path: String
    # @rbs v: Source::Visit
    # @rbs n: Prism::CallNode
    # @rbs operation: Symbol
    # @rbs args: Array[Prism::Node]
    def self.delegator(source, path, v, n, operation, args) #: Given?
      # Another name for one, or a method object of one, makes the methods
      # where no text shows it.
      handed = operation == :alias_method ? args[1] : (args.first if CAPTURES.include?(operation) && !CALLS.include?(n.name))
      return Given.new(path:, visit: v, node: n, receiver: nil, singleton: false, names: [], computed: [n]) if DELEGATORS.include?(word(handed).to_s.to_sym)
      return unless DELEGATORS.include?(operation)
      mapped = %i[delegate instance_delegate single_delegate].include?(operation)
      # A method of the project may have the name, and takes no target so.
      return if mapped && args.none? { target?(source, path, v, n, _1) }
      called = case operation
      when :def_delegator, :def_instance_delegator, :def_single_delegator then args.drop(1).take(1)
      when :def_delegators, :def_instance_delegators, :def_single_delegators then args.drop(1)
      else args.grep_v(Prism::KeywordHashNode)
      end
      keyed = mapped ? keyed(args) : [] #: Array[Prism::Node]
      shown, rest = called.partition { word(_1) }
      rest += keyed
      lists = rest.map { |arg| [arg, listed(source, path, arg)] } #: Array[[Prism::Node, [Array[String], bool]]]
      listed = lists.flat_map { |_, (names, _)| names }
      listed += shown.filter_map { word(_1) } unless n.name == :delegate
      Given.new(path:, visit: v, node: n, receiver: nil, singleton: false, names: listed.uniq, computed: lists.filter_map { |arg, (_, whole)| arg unless whole })
    end

    # The names in the lists that an argument may come from, through a loop, a
    # local, or a constant, and whether the text shows all of them.
    # @rbs source: Source
    # @rbs path: String
    # @rbs argument: Prism::Node
    def self.listed(source, path, argument) #: [Array[String], bool]
      names = [] #: Array[String]
      whole = true
      seen = Set.new.compare_by_identity #: Set[Prism::Node]
      queue = [[path, argument]] #: Array[[String, Prism::Node]]
      queue.each do |file, node|
        values = source.dispatch_values(file, node)
        values.each do |value|
          next unless seen.add?(value)
          case value
          when Prism::SymbolNode, Prism::StringNode then names << value.unescaped
          when Prism::ArrayNode, Prism::SplatNode, Prism::HashNode, Prism::AssocNode then next
          when Prism::AssocSplatNode then value.value&.then { queue << [file, _1] }
          when Prism::LocalVariableReadNode, Prism::ItLocalVariableReadNode
            whole = false if source.dispatch_values(file, value).one?
            next unless value.is_a?(Prism::LocalVariableReadNode) && (written = source.assigned_values(file, value)).any?
            added, still = grown(source, [file], value.name.to_s, Prism::LocalVariableReadNode)
            queue.concat(added)
            whole &&= written.all? { word(_1) } ? added.empty? : still
          when Prism::ConstantReadNode, Prism::ConstantPathNode
            name = value.name.to_s
            writes = constant_values(source, name)
            whole = false if writes.empty?
            queue.concat(writes)
            next if writes.all? { |_, list| list.is_a?(Prism::SymbolNode) || (list.is_a?(Prism::CallNode) && list.name == :freeze) }
            added, still = grown(source, source.ruby_paths, name, Prism::ConstantReadNode)
            queue.concat(added)
            whole &&= writes.all? { |_, list| word(list) } ? added.empty? : still
          when Prism::CallNode
            frozen = value.name == :freeze && value.arguments.nil? ? value.receiver : nil
            frozen ? queue << [file, frozen] : whole = false
          else whole = false
          end
        end
      end
      [names, whole]
    end

    # What a hash at the end of a `delegate` names: Forwardable takes the
    # names for its keys, as in `delegate [:size, :first] => :@list`, and a
    # hash that stands elsewhere may hold them or the options.
    # @rbs args: Array[Prism::Node]
    def self.keyed(args) #: Array[Prism::Node]
      pairs = args.flat_map { _1.is_a?(Prism::KeywordHashNode) ? _1.elements : [] }
      keys = pairs.filter_map { _1.key if _1.is_a?(Prism::AssocNode) }
      return [] if keys.any? { word(_1) == "to" }
      keys + pairs.filter_map { _1.value if _1.is_a?(Prism::AssocSplatNode) }
    end

    # Whether an argument may hold what a `delegate` sends its calls to: a
    # hash or a splat, a name that the text gives a hash, or, in the body of
    # a class, a name that the text gives nothing.
    # @rbs source: Source
    # @rbs path: String
    # @rbs v: Source::Visit
    # @rbs n: Prism::CallNode
    # @rbs argument: Prism::Node
    def self.target?(source, path, v, n, argument) #: bool
      return true if [Prism::KeywordHashNode, Prism::HashNode, Prism::SplatNode].any? { argument.is_a?(_1) }
      return false if word(argument)
      values = source.dispatch_values(path, argument)
      values += values.flat_map { constant?(_1) ? constant_values(source, _1.slice.split("::").last.to_s).map(&:last) : [] }
      return true if values.any? { |value| value.breadth_first_search { _1.is_a?(Prism::HashNode) } }
      own = v.scopes.empty? && (n.receiver.nil? || n.receiver.is_a?(Prism::SelfNode))
      own && values.none? { _1.is_a?(Prism::ArrayNode) }
    end

    # What the texts put into a list or a hash after they wrote it, and
    # whether they show all of it. A text may hand it to code that changes it.
    # @rbs source: Source
    # @rbs paths: Array[String]
    # @rbs name: String
    # @rbs form: singleton(Prism::LocalVariableReadNode) | singleton(Prism::ConstantReadNode)
    def self.grown(source, paths, name, form) #: [Array[[String, Prism::Node]], bool]
      added = [] #: Array[[String, Prism::Node]]
      whole = true
      combines = COMBINES.reject { |operator| source.ruby_paths.any? { writes?(source.text(_1), operator) } } #: Array[Symbol]
      paths.each do |path|
        next unless source.text(path).include?(name)
        still = dropped(source.tree(path).value)
        source.each_visit(path) do |visit|
          node = visit.node
          case node
          when Prism::CallNode
            list = node.receiver
            still.merge([list, *Array(node.arguments&.arguments)].compact) if combines.include?(node.name)
            if list && list?(list, name, form)
              if GROWS.include?(node.name)
                still << list
                given = Array(node.arguments&.arguments)
                given = given.drop(1) if node.name == :insert
                added.concat(given.map { [path, _1] })
                # A block can give a hash or a list its new values.
                whole = false if node.block
              elsif LOOKS.include?(node.name) || (node.name == :freeze && node.arguments.nil?)
                still << list
              end
            end
          when Prism::ParenthesesNode then only(node)&.then { still << _1 } if list?(node, name, form) && still.include?(node)
          when Prism::SplatNode then node.expression&.then { still << _1 }
          when Prism::AssocSplatNode then node.value&.then { still << _1 }
          when Prism::ConstantPathNode then node.parent&.then { still << _1 }
          when Prism::LocalVariableOperatorWriteNode, Prism::LocalVariableOrWriteNode, Prism::LocalVariableAndWriteNode
            added << [path, node.value] if form == Prism::LocalVariableReadNode && node.name.to_s == name
          end
          whole = false if list?(node, name, form) && !still.include?(node)
        end
      end
      [added, whole]
    end

    # Whether a text may write a method with the name of an operator.
    # @rbs text: String
    # @rbs operator: Symbol
    def self.writes?(text, operator) #: bool
      text.match?(/(?:def\s+(?:[\w.]+\.)?|(?:define_method|alias_method|alias)[\s(]+[:"']*)#{Regexp.escape(operator.to_s)}/)
    end

    # Whether the value is the list of the name: a read of it, or a call that
    # gives back the list it ran on, as `ALL << :size` does.
    # @rbs node: Prism::Node
    # @rbs name: String
    # @rbs form: singleton(Prism::LocalVariableReadNode) | singleton(Prism::ConstantReadNode)
    def self.list?(node, name, form) #: bool
      loop do
        return true if named?(node, name, form)
        below = case node
        when Prism::ParenthesesNode then only(node)
        when Prism::CallNode then node.receiver if GIVES_ITSELF.include?(node.name)
        end
        node = below || (return false)
      end
    end

    # The one expression in parentheses.
    # @rbs node: Prism::ParenthesesNode
    def self.only(node) #: Prism::Node?
      body = node.body
      body.body.first if body.is_a?(Prism::StatementsNode) && body.body.one?
    end

    # The nodes whose value goes nowhere: each statement of a file or of the
    # body of a class, and each but the last one elsewhere, where the last one
    # may be what a method or a block gives.
    # @rbs tree: Prism::Node
    def self.dropped(tree) #: Set[Prism::Node]
      found = Set.new.compare_by_identity #: Set[Prism::Node]
      queue = [[tree, true]] #: Array[[Prism::Node, bool]]
      queue.each do |node, nowhere|
        found << node if nowhere
        case node
        when Prism::StatementsNode
          node.body.each { queue << [_1, nowhere || !_1.equal?(node.body.last)] }
        when Prism::ProgramNode, Prism::ClassNode, Prism::ModuleNode, Prism::SingletonClassNode
          node.compact_child_nodes.each { queue << [_1, _1.is_a?(Prism::StatementsNode)] }
        when Prism::IfNode, Prism::UnlessNode, Prism::ElseNode, Prism::BeginNode
          node.compact_child_nodes.each { |below| queue << [below, nowhere && [Prism::StatementsNode, Prism::IfNode, Prism::ElseNode].any? { below.is_a?(_1) }] }
        else node.compact_child_nodes.each { queue << [_1, false] }
        end
      end
      found
    end

    # @rbs node: Prism::Node
    # @rbs name: String
    # @rbs form: singleton(Prism::LocalVariableReadNode) | singleton(Prism::ConstantReadNode)
    def self.named?(node, name, form) #: bool
      case node
      when Prism::ConstantPathNode then form == Prism::ConstantReadNode && node.name.to_s == name
      when Prism::ConstantReadNode, Prism::LocalVariableReadNode then node.is_a?(form) && node.name.to_s == name
      else false
      end
    end

    # What the texts write to a constant of the name, in any class.
    # @rbs source: Source
    # @rbs name: String
    def self.constant_values(source, name) #: Array[[String, Prism::Node]]
      found = [] #: Array[[String, Prism::Node]]
      source.ruby_paths.each do |path|
        next unless source.text(path).include?(name)
        source.each_visit(path) do |v|
          case (node = v.node)
          when Prism::ConstantWriteNode, Prism::ConstantOrWriteNode, Prism::ConstantAndWriteNode, Prism::ConstantOperatorWriteNode
            found << [path, node.value] if node.name.to_s == name
          when Prism::ConstantPathWriteNode, Prism::ConstantPathOrWriteNode, Prism::ConstantPathAndWriteNode, Prism::ConstantPathOperatorWriteNode
            found << [path, node.value] if node.target.name.to_s == name
          # It may be any of the values.
          when Prism::MultiWriteNode
            found << [path, node.value] if (node.lefts + node.rights).any? { (_1.is_a?(Prism::ConstantTargetNode) || _1.is_a?(Prism::ConstantPathTargetNode)) && _1.name.to_s == name }
          end
        end
      end
      found
    end

    # The arguments that name what a maker makes, and what stands in front.
    # @rbs operation: Symbol
    # @rbs args: Array[Prism::Node]
    def self.named_by(operation, args) #: [Array[Prism::Node], String]
      case operation
      when :define_method, :redefine_method, :alias_method then [args.take(1), ""]
      when :def_delegator, :def_instance_delegator then [[args[2] || args[1]].compact, ""]
      when :def_delegators, :def_instance_delegators then [args.drop(1), ""]
      when :delegate, :instance_delegate
        names, options = args.partition { !_1.is_a?(Prism::KeywordHashNode) }
        pairs = options.flat_map { _1.is_a?(Prism::KeywordHashNode) ? _1.elements : [] }
        names += pairs.filter_map { _1.value if _1.is_a?(Prism::AssocSplatNode) } if names.empty?
        given = pairs.to_h { |pair| [pair.is_a?(Prism::AssocNode) ? word(pair.key) : nil, pair] }
        # Forwardable writes `delegate [:size, :first] => :@list`.
        keys = pairs.filter_map { _1.key if _1.is_a?(Prism::AssocNode) }
        keys = keys.take(0) if given.key?("to")
        keys.each { |key| names += key.is_a?(Prism::ArrayNode) ? key.elements : [key] }
        prefix = given["prefix"]&.then { _1.value if _1.is_a?(Prism::AssocNode) }
        to = given["to"]&.then { _1.value if _1.is_a?(Prism::AssocNode) }
        lead = prefix.is_a?(Prism::TrueNode) ? word(to) : word(prefix)
        [names, lead ? "#{lead}_" : ""]
      else [args, ""]
      end
    end

    # @rbs operation: Symbol
    # @rbs name: String
    def self.spelled(operation, name) #: Array[String]
      case operation
      when :attr_writer then ["#{name}="]
      when :attr_accessor then [name, "#{name}="]
      else [name]
      end
    end

    # The names that a literal string of code may give a method, nil where the
    # text is made at run time. Every word of such a string counts, since it
    # may make a method in any way.
    # @rbs code: Prism::Node
    def self.coded(code) #: Array[String]?
      text = word(code)
      text ||= code.parts.map { word(_1) or return nil }.join if code.is_a?(Prism::InterpolatedStringNode)
      text&.scan(/[[:alpha:]_][[:alnum:]_]*[?!=]?/)&.flat_map { [_1.to_s, _1.to_s.delete_suffix("=")] }&.uniq
    end

    # @rbs source: Source
    # @rbs hierarchy: Hierarchy
    # @rbs names: RunTimeName
    # @rbs evaluated: ReplacedBodies
    # @rbs owners: Array[String]
    # @rbs lacking: Array[String] -- the classes that raise at a call of the method
    # @rbs target: Target
    # @rbs new_name: String
    # @rbs delegates: Array[Delegations::Line] -- the lines that the rename follows
    def initialize(source, hierarchy, names, evaluated, owners:, lacking:, target:, new_name:, delegates: []) #: void
      @source = source
      @hierarchy = hierarchy
      @names = names
      @evaluated = evaluated
      @owners = owners
      @lacking = lacking
      @target = target
      @new_name = new_name
      @delegates = delegates
      @written = {} #: Hash[Symbol, bool]
    end

    def find #: Array[[String, ObjectMethods::Found]]
      made + delegated + opened + mixed + unnamed
    end

    # Each answers names that its class does not write.
    HOLDERS = %w[SimpleDelegator Delegator DelegateClass OpenStruct OrderedOptions InheritableOptions].freeze #: Array[String]
    # Each makes a class with the methods that its arguments name.
    STRUCTS = %w[Struct Data].freeze #: Array[String]
    # Each takes a title, or a script for the browser, and no name.
    TELLS = %i[test it describe context specify execute_script evaluate_script].freeze #: Array[Symbol]
    # Each names a method of the class whose body it stands in.
    NAMES = %i[attr_reader attr_writer attr_accessor private public protected].freeze #: Array[Symbol]
    # Each calls the method that its argument names on what the list holds.
    FOLDS = %i[inject reduce].freeze #: Array[Symbol]
    # What a text has to hold before it can give an object a method by a name
    # that it does not spell.
    GIVES = /#{(HOLDERS + STRUCTS).join("|")}|define_singleton_method|method_missing|\bload\b|[:"'](?:#{(MAKERS + EVALUATORS).join("|")})\b|%[wWiI]/n #: Regexp

    # Whether the project's text may give the name to an object of a class
    # that is none of these: by a maker, a string of code, or a name made at
    # run time, or by a class that answers what another object does.
    # @rbs classes: Array[String]
    def elsewhere?(classes) #: bool
      return true if sites.given.any? do |given|
        next false if own_body?(given.receiver, given.visit, classes)
        next true if (names_of(given) & [@target.name, "method_missing"]).any?
        given.computed.any? do |arg|
          next false unless unknown?(given, arg, @target.name)
          # `attr_reader(*NAMES)` takes what the text writes in the list.
          names, whole = GivenMethods.listed(@source, given.path, arg)
          !whole || names.any? { |name| [name, "#{name}="].include?(@target.name) }
        end
      end
      @source.ruby_paths.any? { |path| gives?(path, classes) }
    end

    # Each call whose text shows neither the method it runs nor what it hands
    # it. One that ran `attr_accessor` would give a class any name.
    def hidden_sends #: Array[[String, Integer]]
      @source.ruby_paths.flat_map do |path|
        next [] unless @source.text(path).match?(/#{(SENDS + CAPTURES + FOLDS).join("|")}/n)
        found = [] #: Array[[String, Integer]]
        @source.each_visit(path) { |v| found << [path, v.node.location.start_line] if (n = v.node).is_a?(Prism::CallNode) && hidden_send?(path, v, n) }
        found
      end.uniq
    end

    private

    # Whether the text may give an object the name. A literal of the name may
    # do it in more ways than a list could hold: a struct made by another
    # method, the key of some data, the alias of a column in SQL. So each one
    # counts, but the word in a title.
    # @rbs path: String
    # @rbs classes: Array[String]
    def gives?(path, classes) #: bool
      text = @source.text(path)
      return false unless text.include?(bare.b) || text.match?(GIVES)
      told = Set.new.compare_by_identity #: Set[Prism::Node]
      made = Set.new.compare_by_identity #: Set[Prism::Node]
      handed = Set.new.compare_by_identity #: Set[Prism::Node?]
      found = false
      @source.each_visit(path) do |v|
        case (n = v.node)
        when Prism::CallNode
          told.merge(Array(n.arguments&.arguments)) if NAMES.include?(n.name) && own_body?(n.receiver, v, classes)
          told.merge(Array(n.arguments&.arguments).flat_map { _1.is_a?(Prism::InterpolatedStringNode) ? [_1, *_1.parts] : [_1] }) if TELLS.include?(n.name) && !written?(n.name)
          made << n.receiver if n.receiver && members_shown?(path, n)
          found ||= HOLDERS.include?(n.name.to_s) || (n.name == :load && loads?(n)) ||
            (n.name == :define_singleton_method && !shown?(path, n.arguments&.arguments&.first))
          handed << n.arguments&.arguments&.first if (SENDS + CAPTURES).include?(n.name) && n.arguments
        when Prism::ConstantReadNode, Prism::ConstantPathNode
          found ||= HOLDERS.include?(n.name.to_s) || (STRUCTS.include?(n.name.to_s) && !made.include?(n))
        when Prism::DefNode
          found ||= n.name == :method_missing || (n.name.to_s == @target.name && (v.singleton || v.scopes.any? || !n.receiver.nil?))
        when Prism::SymbolNode, Prism::StringNode, Prism::XStringNode
          word = n.unescaped.scrub
          found ||= ["method_missing", "define_singleton_method", *STRUCTS, *HOLDERS].include?(word) || (word == "load" && unread_ruby?) ||
            (!handed.include?(n) && (MAKERS + EVALUATORS).include?(word.to_sym)) || (!told.include?(n) && word.match?(/(?<!\w)#{Regexp.escape(bare)}(?!\w)/))
        end
      end
      found
    end

    # Whether the line stands in the body of one of the classes, and what it
    # gives goes to the objects of that class. A block or a def around it may
    # run on another class, and `class << self` gives the class itself.
    # @rbs receiver: Prism::Node?
    # @rbs visit: Source::Visit
    # @rbs classes: Array[String]
    def own_body?(receiver, visit, classes) #: bool
      receiver.nil? && !visit.singleton && visit.scopes.empty? && classes.include?(visit.owner)
    end

    # Whether the call runs a method that the text does not show, with a value
    # it does not show either: that may be a maker and the name.
    # @rbs path: String
    # @rbs visit: Source::Visit
    # @rbs node: Prism::CallNode
    def hidden_send?(path, visit, node) #: bool
      args = Array(node.arguments&.arguments)
      passed = node.block.is_a?(Prism::BlockArgumentNode) ? node.block.expression : nil
      if FOLDS.include?(node.name)
        return false if node.block.is_a?(Prism::BlockNode) && args.size < 2
        operation = passed || args.last
      elsif (SENDS + CAPTURES).include?(node.name)
        operation = args.first
        return false if SENDS.include?(node.name) && !operation.is_a?(Prism::SplatNode) && args.drop(1).all? { plain?(path, _1) }
      end
      return false if operation.nil? || GivenMethods.word(operation)
      values = @names.values(path, visit, operation)
      values.nil? || values.any? { |value| [*MAKERS, *EVALUATORS, *SENDS, *CAPTURES, :define_singleton_method, :load].any? { value.match?(_1.to_s) } }
    end

    # Whether the text shows that the value is no name, or which one it is.
    # @rbs path: String
    # @rbs node: Prism::Node
    def plain?(path, node) #: bool
      return true if [Prism::IntegerNode, Prism::FloatNode, Prism::NilNode, Prism::TrueNode, Prism::FalseNode].any? { node.is_a?(_1) }
      shown?(path, node)
    end

    # The name as a symbol, a reader, or a column spells it.
    def bare = @target.name.delete_suffix("=") #: String

    # Whether the project writes a method of the name itself.
    # @rbs name: Symbol
    def written?(name) #: bool
      @written.fetch(name) do
        @written[name] = sites.given.any? { names_of(_1).include?(name.to_s) } || @source.ruby_paths.any? { @source.text(_1).match?(/\bdef\s+(?:\w+\.)?#{name}\b/n) }
      end
    end

    # Whether the call makes a struct, and its text shows every member.
    # @rbs path: String
    # @rbs node: Prism::CallNode
    def members_shown?(path, node) #: bool
      return false unless %i[new define].include?(node.name) && !node.block.is_a?(Prism::BlockArgumentNode)
      Array(node.arguments&.arguments).all? do |arg|
        next arg.elements.all? { _1.is_a?(Prism::AssocNode) && GivenMethods.word(_1.key) == "keyword_init" } if arg.is_a?(Prism::KeywordHashNode)
        shown?(path, arg)
      end
    end

    # Whether the text shows each name that the argument holds. A name that is
    # the method's own is a literal, and counts as one.
    # @rbs path: String
    # @rbs argument: Prism::Node?
    def shown?(path, argument) #: bool
      return false if argument.nil?
      !GivenMethods.word(argument).nil? || GivenMethods.listed(@source, path, argument).last
    end

    # Whether the call runs a file of the project, and not a program of a gem.
    # @rbs node: Prism::CallNode
    def loads?(node) #: bool
      return false unless node.receiver.nil? || node.receiver.is_a?(Prism::SelfNode) || node.receiver&.slice.to_s.match?(/\A(?:::)?Kernel\z/)
      node.arguments&.arguments&.first&.slice.to_s.match?(/\AGem\.(?:activate_)?bin_path\b/) ? false : unread_ruby?
    end

    # Whether the node may make a method or a class.
    # @rbs node: Prism::Node
    def defines?(node) #: bool
      return true if [Prism::DefNode, Prism::ClassNode, Prism::SingletonClassNode, Prism::ModuleNode, Prism::AliasMethodNode].any? { node.is_a?(_1) }
      return (HOLDERS + STRUCTS).include?(node.name.to_s) if node.is_a?(Prism::ConstantReadNode) || node.is_a?(Prism::ConstantPathNode)
      node.is_a?(Prism::CallNode) && (MAKERS + EVALUATORS + SENDS + CAPTURES + %i[define_singleton_method]).include?(node.name)
    end

    # Whether a file with no mark of Ruby in its name or its first line, which
    # `load` takes as well, may give an object the name.
    def unread_ruby? #: bool
      known = @unread_ruby
      return known unless known.nil?
      @unread_ruby = @source.other_paths.any? do |path|
        next false if path.end_with?(".rbs")
        text = @source.text(path)
        next false unless text.include?(bare.b) || text.match?(/#{GIVES}|define_method/n)
        # A picture or a list of words may parse too, and defines nothing.
        parsed = Prism.parse(text)
        parsed.success? && !parsed.value.breadth_first_search { defines?(_1) }.nil?
      end
    end

    def sites = @source.given_sites #: Sites

    # Each name that one of the classes must not gain, with those classes. A
    # class with the method answers the call itself, and its method_missing
    # is never asked.
    def watched #: Hash[String, Array[String]]
      names = { @target.name => @owners | @lacking, @new_name => @owners | @lacking } #: Hash[String, Array[String]]
      names["method_missing"] = @lacking unless @lacking.empty?
      names
    end

    def made #: Array[[String, ObjectMethods::Found]]
      sites.given.filter_map do |given|
        line = given.node.location.start_line
        shown = one_line(given.node)
        hit = watched.find { |name, classes| names_of(given).include?(name) && !followed?(given, name) && reaches?(given, name, classes) }
        next [given.path, found(line, "#{shown} may give a class or an object the method #{hit.first}", "declare the method in the RBS, or rename by hand")] if hit
        open = given.computed.any? { |arg| watched.keys.any? { |name| unknown?(given, arg, name) } }
        next unless open && !in_body?(given) && reaches?(given, nil, @owners | @lacking)
        [given.path, found(line, "#{shown} makes a method by a name made at run time", nil)]
      end
    end

    # A method that calls the old name on an object that no text here names.
    # The checker sees no call in such a line.
    def delegated #: Array[[String, ObjectMethods::Found]]
      sites.delegators.filter_map do |given|
        line = given.node.location.start_line
        if given.names.include?(@target.name)
          next [given.path, found(line, "#{one_line(given.node)} makes #{@target.name}, which calls the method of that name on another object", "write the method as a def, or rename by hand")]
        end
        next unless given.computed.any? { unknown?(given, _1, @target.name) }
        [given.path, found(line, "#{one_line(given.node)} makes a method that calls a name made at run time", nil)]
      end
    end

    # Whether the rename takes the method that the line makes along.
    # @rbs given: Given
    # @rbs name: String
    def followed?(given, name) #: bool
      place = given.node.location
      name == @target.name && @delegates.any? { _1.path == given.path && _1.offset.between?(place.start_offset, place.end_offset) }
    end

    # Whether ObjectMethods asks about the computed name already.
    # @rbs given: Given
    def in_body?(given) #: bool
      node = given.node
      given.receiver.nil? && given.visit.scopes.empty? && node.is_a?(Prism::CallNode) && ObjectMethods::DEFINERS.include?(node.name)
    end

    # @rbs given: Given
    def names_of(given) #: Array[String]
      node = given.node
      return given.names unless given.computed.any? && node.is_a?(Prism::CallNode) && EVALUATORS.include?(node.name)
      @evaluated.coded_defs(given.path, node) || []
    end

    # Whether an argument with no name in the text may be the name.
    # @rbs given: Given
    # @rbs arg: Prism::Node
    # @rbs name: String
    def unknown?(given, arg, name) #: bool
      node = given.node
      return @evaluated.coded_defs(given.path, node).nil? if node.is_a?(Prism::CallNode) && EVALUATORS.include?(node.name)
      patterns = @names.values(given.path, given.visit, arg) or return true
      patterns.any? { _1.match?(name) || _1.match?(name.delete_suffix("=")) }
    end

    # A body opened under a constant that holds a class of another name.
    def opened #: Array[[String, ObjectMethods::Found]]
      watched.keys.flat_map do |name|
        (sites.defs[name] || []).select { |_, v| renamed?(v.owner) && v.singleton == singleton? }.map do |path, v|
          [path, found(v.node.location.start_line, "def #{name} is written in #{v.owner}, a constant that holds a class or module of another name", "open the class by its own name")]
        end
      end
    end

    # Each use of a module of the project that holds one of the names.
    def mixed #: Array[[String, ObjectMethods::Found]]
      rows = [] #: Array[[String, ObjectMethods::Found]]
      held.each do |mod, names|
        hits = names.select { |name| watched.key?(name) && !(name == @target.name && @owners.include?(mod)) }
        next if hits.empty?
        last = mod.split("::").last.to_s
        uses = (sites.uses[last] || []).reject { |use| other?(use, mod) || placed?(use, mod, watched.slice(*hits).values.flatten.uniq) }
        places = sites.spelled[last] || []
        uses.each { |use| places += [[use.path, use.node.location.start_line]] }
        places.each { |path, line| rows << [path, found(line, "#{mod} has a method #{hits.first}, and this may put it on an object that the RBS does not say has it", "include the module in the body of its class and declare that in the RBS, or rename by hand")] }
      end
      rows
    end

    # Each mixin of a module that the text does not name, as `include
    # Object.const_get(name)`, where a module of the project holds one of the
    # names and an object of the classes may be given it.
    def unnamed #: Array[[String, ObjectMethods::Found]]
      mod, names = held.find { |one, given| given.any? { |name| watched.key?(name) && !(name == @target.name && @owners.include?(one)) } }
      return [] unless mod && names
      sites.unnamed.select { gains?(_1) }.map do |use|
        [use.path, found(use.node.location.start_line, "#{one_line(use.mixer || use.node)} mixes in a module that the text does not name, and #{mod} has a method #{names.first}", nil)]
      end
    end

    # Whether a mixin may reach one of the classes by what it stands on.
    # @rbs use: Use
    def gains?(use) #: bool
      mixer = use.mixer or return true
      receiver = mixer.receiver
      named = receiver if receiver && GivenMethods.constant?(receiver)
      return true unless named || ((receiver.nil? || receiver.is_a?(Prism::SelfNode)) && use.visit.scopes.empty?)
      owner = named ? constant(use.visit, named) : use.visit.owner
      # A module or a body that the RBS does not know may be in any class.
      return true if owner.nil? || owner.end_with?("(object)") || sites.modules.key?(owner) || renamed?(owner) || ANY.include?(owner)
      classes = @owners | @lacking
      [true, false].any? { |on_class| @names.related?(owner, on_class, classes, @target.kind) }
    end

    # The methods that each module of the project gives an object it is put
    # on, the ones of the modules in it included.
    def held #: Hash[String, Array[String]]
      own = sites.modules.transform_values { [] } #: Hash[String, Array[String]]
      watched.each_key { |name| (sites.defs[name] || []).each { |_, v| own[v.owner]&.push(name) unless v.singleton } }
      sites.given.each do |given|
        receiver = given.receiver
        mod = receiver ? constant(given.visit, receiver) : (given.visit.owner if given.visit.scopes.empty? && !given.singleton)
        own[mod]&.concat(names_of(given) & watched.keys) if mod
      end
      own.to_h do |mod, names|
        # A concern gives the class what its ClassMethods holds.
        given = singleton? ? names + own.fetch("#{mod}::ClassMethods", []) : names
        [mod, (given + @hierarchy.ancestors(mod, :instance).flat_map { own.fetch(_1, []) }).uniq]
      end
    end

    # Whether the use names another module of the same last name.
    # @rbs use: Use
    # @rbs mod: String
    def other?(use, mod) #: bool
      named = constant(use.visit, use.node)
      !named.nil? && named != mod
    end

    # Whether the RBS holds the mixin that a use writes, or its class is apart
    # from the ones asked about.
    # @rbs use: Use
    # @rbs mod: String
    # @rbs classes: Array[String]
    def placed?(use, mod, classes) #: bool
      mixer = use.mixer or return false
      operation, = GivenMethods.dispatched(mixer)
      return false unless %i[include prepend extend].include?(operation)
      receiver = mixer.receiver
      if receiver.nil? || receiver.is_a?(Prism::SelfNode)
        owner = use.visit.owner
        # `class << card` opens one object.
        return false if owner.end_with?("(object)")
        return hosts(owner).any? { holds?(_1, mod) } if use.visit.scopes.any?
        on_class = operation == :extend || use.visit.singleton
      else
        owner = constant(use.visit, receiver)
        return operation == :extend && apart?(use, mixer, classes) unless owner
        on_class = operation == :extend
      end
      return true if holds?(owner, mod)
      return false if renamed?(owner) || sites.modules.key?(owner)
      # A class with no RBS that stands below one of them is refused by itself.
      return true unless @hierarchy.known?(owner)
      # A concern gives its class methods by an include.
      on_class = true if singleton? && !on_class && sites.modules.key?("#{mod}::ClassMethods")
      on_class != singleton? || !@names.related?(owner, on_class, classes, @target.kind)
    end

    # Whether the checker knows the object that a module is put on for one of
    # another class.
    # @rbs use: Use
    # @rbs mixer: Prism::CallNode
    # @rbs classes: Array[String]
    def apart?(use, mixer, classes) #: bool
      types = @names.receivers(use.path, use.visit, mixer)
      !types.nil? && types.none? { |name, on_class| ANY.include?(name) || @names.receiver_related?(name, on_class, classes, @target.kind) }
    end

    # @rbs owner: String
    # @rbs mod: String
    def holds?(owner, mod) #: bool
      @hierarchy.ancestors(owner, :instance).include?(mod) || @hierarchy.ancestors(owner, :singleton).include?(mod)
    end

    # The classes that the RBS gives a module to, or the class itself.
    # @rbs owner: String
    def hosts(owner) #: Array[String]
      @hierarchy.known?(owner) ? [owner, *@hierarchy.below(owner)] : []
    end

    # Whether what a place makes may be a method of one of the classes that
    # the RBS does not say.
    # @rbs given: Given
    # @rbs name: String?
    # @rbs classes: Array[String]
    def reaches?(given, name, classes) #: bool
      visit = given.visit
      receiver = given.receiver
      # A name made at run time on an object that the text does not show is
      # the premise of each rename. Where a class without the method may stand
      # at a call, it is said there, since that class must not gain it.
      unshown = !name.nil? || @lacking.any?
      return unshown if opens_any?(given)
      if receiver.nil? || receiver.is_a?(Prism::SelfNode)
        owner = visit.owner
        return given.singleton == singleton? && !said?(owner, name) && (renamed?(owner) || related?(owner, classes)) if visit.scopes.empty?
        # Self in a def or a block may be another object, as in a macro that
        # a class gets by `extend` or from Class itself.
        return unshown || related?(owner, classes) unless name
        # Where the RBS gives a class of this body the method, this is the
        # place that makes it.
        mine = hosts(owner)
        return true if mine.none? { said?(_1, name) }
        # One of them may have the line of RBS and another lack it.
        return mine.any? { |one| !sites.modules.key?(one) && related?(one, classes) && !@hierarchy.answers?(one, @target.kind, name) }
      end
      owner = constant(visit, receiver)
      if owner
        # `Module.instance_method(:define_method)` is bound to any class.
        return unshown if ANY.include?(owner)
        return false if singleton? || said?(owner, name)
        # What a module holds counts by the uses of the module.
        return !sites.modules.key?(owner) && related?(owner, classes)
      end
      # The type of an object's own class says nothing of the object.
      if receiver.is_a?(Prism::CallNode) && receiver.name == :singleton_class
        outer = constant(visit, receiver.receiver) if receiver.receiver
        return outer ? singleton? && !said?(outer, name) && related?(outer, classes) : unshown
      end
      types = @names.receivers(given.path, visit, GivenMethods.subject(given.node)) if given.node.is_a?(Prism::CallNode)
      return unshown unless types
      # An object of the type Class may be any class, as what a hook is given.
      # So may one of the type Object, and one of singleton(Object).
      return unshown if types.any? { |type, _| ANY.include?(type) }
      types.any? { |type, _| related?(type, classes) }
    end

    # Whether a string of code may open any class: one with no class around
    # it, or one that names a constant.
    # @rbs given: Given
    def opens_any?(given) #: bool
      node = given.node
      return false unless node.is_a?(Prism::CallNode)
      operation, args = GivenMethods.dispatched(node)
      return true if operation == :eval || GivenMethods.sequence?(node, operation)
      EVALUATORS.include?(operation) && !args.empty? && args.fetch(0).slice.match?(/\b[A-Z]/)
    end

    # Whether the RBS of the class itself declares the method.
    # @rbs owner: String
    # @rbs name: String?
    def said?(owner, name) #: bool
      return false unless name
      kind = @target.kind
      @hierarchy.answers?(owner, kind, name) && @hierarchy.reached(singleton? ? "singleton(#{owner})" : owner, name) == "#{owner}#{@target.separator}#{name}"
    end

    # @rbs owner: String
    # @rbs classes: Array[String]
    def related?(owner, classes) = owner != "::Object" && @names.related?(owner, singleton?, classes, @target.kind) #: bool

    def singleton? = @target.kind == :singleton #: bool

    # Whether a body opens a constant that the text writes, and that the RBS
    # does not know as a class of its own.
    # @rbs owner: String
    def renamed?(owner) #: bool
      sites.aliases.include?(owner.split("::").last.to_s) && !@hierarchy.known?(owner)
    end

    # The class or module that a constant names in its nesting, nil for any
    # other expression.
    # @rbs v: Source::Visit
    # @rbs node: Prism::Node
    def constant(v, node) #: String?
      return unless node.is_a?(Prism::ConstantReadNode) || node.is_a?(Prism::ConstantPathNode)
      name = node.slice
      nesting = name.start_with?("::") || v.owner == "::Object" ? [] : v.owner.split("::").reject(&:empty?) #: Array[String]
      name = name.delete_prefix("::")
      nesting.size.downto(0) do |size|
        full = "::#{[*nesting.first(size), name].join("::")}"
        return full if @hierarchy.known?(full) || sites.modules.key?(full)
      end
      nil
    end

    # @rbs node: Prism::Node
    def one_line(node) = node.slice.lines.first.to_s.strip #: String

    # @rbs line: Integer
    # @rbs reason: String
    # @rbs fix: String?
    def found(line, reason, fix) = ObjectMethods::Found.new(line:, reason:, fix:) #: ObjectMethods::Found
  end
end
