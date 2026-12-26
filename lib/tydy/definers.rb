# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # The places where the project's Ruby gives a method a name: `define_method`
  # and its like, `attr_*`, `Struct.new`, code in a string, a macro of a
  # library. An object can only answer a name that one of them gave, or that a
  # def, a library, or data gave, so this is one question in place of a search
  # through every way to spell a name. Each place has to show its names: a
  # literal, a list written out that a block walks, a parameter of a method
  # whose every call shows it, or a pattern whose letters rule the asked name
  # out. A place that shows none may give any name. It follows no value it
  # does not know, and knows Prism and the source, not types.
  class Definers
    # A def, a block, a lambda, or a class body, with the call a block is given to.
    Frame = Data.define(
      :node, #: Prism::Node
      :call, #: Prism::CallNode?
      :outer #: Frame?
    )
    # A call, where it stands.
    Place = Data.define(
      :path, #: String
      :node, #: Prism::CallNode
      :frame #: Frame?
    )

    # What an interpolation leaves open in a name.
    HOLE = "\0"

    # Calls whose first argument is the name.
    FIRST = %i[define_method define_singleton_method alias_method redefine_method redefine_singleton_method silence_redefinition_of_method
      alias_attribute let let! subject subject! receive stub stubs expects scope has_many has_one belongs_to has_and_belongs_to_many
      has_one_attached has_many_attached has_rich_text has_secure_password has_secure_token delegated_type enum store].freeze #: Array[Symbol]

    # Calls each of whose arguments may be a name.
    ALL = %i[attr attr_reader attr_writer attr_accessor delegate def_delegator def_delegators def_instance_delegator def_instance_delegators
      def_single_delegator def_single_delegators instance_delegate single_delegate mattr_reader mattr_writer mattr_accessor cattr_reader
      cattr_writer cattr_accessor thread_mattr_reader thread_mattr_writer thread_mattr_accessor thread_cattr_accessor class_attribute
      config_accessor attribute attributes store_accessor define_attribute_method define_attribute_methods define_model_callbacks
      define_callbacks helper_method receive_messages].freeze #: Array[Symbol]

    # Calls that run a text as code.
    CODE = %i[class_eval module_eval instance_eval eval].freeze #: Array[Symbol]

    # Calls that make methods of a text that is not at the call.
    CLOSED = %i[def_method def_module def_class].freeze #: Array[Symbol]

    SENDS = %i[send public_send __send__].freeze #: Array[Symbol]

    # A method that defines others, held as a value, may be run with any name.
    HELD = %w[define_method define_singleton_method alias_method redefine_method redefine_singleton_method attr_reader attr_writer attr_accessor
      class_eval module_eval instance_eval class_attribute mattr_accessor cattr_accessor].freeze #: Array[String]

    # Calls on self in a class body that take no name of a new method.
    PLAIN = %i[include extend prepend private public protected private_constant public_constant module_function require require_relative raise
      private_class_method public_class_method undef_method remove_method puts using freeze loop lambda proc].freeze #: Array[Symbol]

    # Calls that hand each element of a list to the first parameters of a block.
    WALKS = %i[each each_with_index each_with_object each_pair map flat_map filter_map to_h select filter reject index_with each_entry].freeze #: Array[Symbol]

    # Calls that run their block as a class body.
    OPENS = %i[included prepended class_methods concerning class_eval class_exec module_eval with_options on_load].freeze #: Array[Symbol]

    # Calls in a class body of a test that run their block on a test, where a
    # call on self is an instance's.
    TESTS = %i[test setup teardown it specify example before after around let let! subject subject!].freeze #: Array[Symbol]

    # Calls that give the elements of their list, or some of them.
    SAME = %i[freeze dup to_a compact uniq sort reverse flatten to_set without excluding select reject filter index_by index_with each_with_index each to_h].freeze #: Array[Symbol]

    # Calls that give the text or the symbol they stand on.
    NAME = %i[to_s to_sym to_str freeze dup itself intern -@ +@].freeze #: Array[Symbol]

    CHANGES = %i[<< push append concat unshift insert replace []= store add merge! update].freeze #: Array[Symbol]

    # The most names one place may show.
    MOST = 500

    # @rbs @source: Source
    # @rbs @calls: Hash[Symbol, Array[Place]]
    # @rbs @constants: Hash[Symbol, Array[[Prism::Node, Frame?]]]
    # @rbs @supers: Set[Symbol]
    # @rbs @words: Set[String]
    # @rbs @built: Set[String]
    # @rbs @extended: Set[Symbol]
    # @rbs @defs: Set[Symbol]
    # @rbs @tests: Set[Symbol]
    # @rbs @held: Array[[String, Prism::Node]]
    # @rbs @structs: Array[[String, Prism::Node]]
    # @rbs @busy: Array[[Prism::Node, Symbol]]
    # @rbs @names: Hash[String, String]?
    # @rbs @open: String?

    # @rbs source: Source
    def initialize(source) #: void
      @source = source
      @calls = {}
      @constants = {}
      @supers = Set.new
      @words = Set.new
      @built = Set.new
      @extended = Set.new
      @defs = Set.new
      @tests = Set.new
      @held = []
      @structs = []
      @busy = []
    end

    # The first place that may give a method this name, or nil.
    # @rbs name: String
    def may_give(name) #: String?
      asked = [name, name.sub(/[?!=]\z/, "")].uniq
      return "#{@open} gives a method a name that the text does not show" if names && @open
      names.each do |pattern, at|
        letters = /\A#{pattern.split(HOLE, -1).map { Regexp.escape(_1) }.join(".*")}\z/m
        return "#{at} gives a method the name #{pattern.gsub(HOLE, "*")}" if (pattern.include?(HOLE) || @built.include?(pattern)) && asked.any? { letters.match?(_1) }
      end
      nil
    end

    private

    # Each name or pattern that a place gives, with the first place.
    def names #: Hash[String, String]
      @names ||= begin
        found = {} #: Hash[String, String]
        @source.ruby_paths.each { |path| walk(path, @source.tree(path).value, nil, nil) }
        used = Set.new.compare_by_identity #: Set[Prism::Node]
        @calls.each_value do |places|
          places.each do |place|
            given = given_by(place, used)
            at = "#{place.path}:#{place.node.location.start_line}"
            unless given
              @open ||= at
              next
            end
            # A macro of a library adds words of its own to the name.
            given = given.flat_map { |one| one.include?(HOLE) ? [one, "#{HOLE}#{one}#{HOLE}"] : [one] } unless core?(place.node)
            given.each { found[_1] ||= at }
          end
        end
        path, node = (@held.reject { used.include?(_1.last) } + @structs).first
        @open ||= "#{path}:#{node.location.start_line}" if node
        found
      end
    end

    # @rbs path: String
    # @rbs node: Prism::Node
    # @rbs frame: Frame?
    # @rbs parent: Prism::Node?
    def walk(path, node, frame, parent) #: void
      inner = frame
      case node
      when Prism::CallNode
        (@calls[node.name] ||= []) << Place.new(path:, node:, frame:)
        extended(node) if node.name == :extend
      when Prism::DefNode
        @defs << node.name
        # A def right in a class body is an instance's, and no call there reaches it.
        @tests << node.name if TESTS.include?(node.name) && (node.receiver || !frame&.node.is_a?(Prism::ClassNode))
        inner = Frame.new(node:, call: nil, outer: frame)
      when Prism::BlockNode, Prism::LambdaNode
        inner = Frame.new(node:, call: parent.is_a?(Prism::CallNode) ? parent : nil, outer: frame)
      when Prism::ClassNode, Prism::ModuleNode, Prism::SingletonClassNode
        inner = Frame.new(node:, call: nil, outer: frame)
      when Prism::ConstantWriteNode
        (@constants[node.name] ||= []) << [node.value, frame]
      when Prism::ConstantPathWriteNode
        (@constants[node.target.name || :""] ||= []) << [node.value, frame]
      when Prism::ConstantOrWriteNode, Prism::ConstantOperatorWriteNode, Prism::ConstantAndWriteNode, Prism::ConstantTargetNode
        (@constants[node.name] ||= []) << [node, frame]
      when Prism::SuperNode, Prism::ForwardingSuperNode
        around = frame
        around = around.outer while around && !around.node.is_a?(Prism::DefNode)
        name = around&.node
        @supers << name.name if name.is_a?(Prism::DefNode)
      when Prism::SymbolNode, Prism::StringNode
        @words << node.unescaped
        # A symbol can name an alias, and a string can define a class method
        # through class_eval. Collect both before deciding about any block.
        node.unescaped.b.scan(/[a-z_]+!?/n) do |word|
          @tests << word.to_sym if word.is_a?(String) && TESTS.include?(word.to_sym)
        end
        @held << [path, node] if HELD.include?(node.unescaped)
      when Prism::ConstantReadNode, Prism::ConstantPathNode
        @structs << [path, node] if %i[Struct Data].include?(node.name) && held?(node, parent)
      end
      node.compact_child_nodes.each { walk(path, _1, inner, node) }
    end

    # @rbs node: Prism::Node
    def core?(node) #: bool
      node.is_a?(Prism::CallNode) && (HELD.include?(node.name.to_s) || CODE.include?(node.name) || %i[new define].include?(node.name))
    end

    # @rbs node: Prism::CallNode
    def extended(node) #: void
      Array(node.arguments&.arguments).each do |one|
        @extended << (one.name || :"") if one.is_a?(Prism::ConstantReadNode) || one.is_a?(Prism::ConstantPathNode)
      end
    end

    # Whether `Struct` goes somewhere as a value, to be sent `new` there.
    # @rbs node: Prism::ConstantReadNode | Prism::ConstantPathNode
    # @rbs parent: Prism::Node?
    def held?(node, parent) #: bool
      return false if node.is_a?(Prism::ConstantPathNode) && !node.parent.nil?
      case parent
      when Prism::ConstantWriteNode, Prism::LocalVariableWriteNode, Prism::InstanceVariableWriteNode, Prism::ArrayNode, Prism::AssocNode, Prism::ClassNode then true
      when Prism::ArgumentsNode then node.name == :Struct
      else false
      end
    end

    # The names a call gives, none where it gives none, or nil where the text
    # does not show them.
    # @rbs place: Place
    # @rbs used: Set[Prism::Node]
    def given_by(place, used) #: Array[String]?
      node = place.node
      args = Array(node.arguments&.arguments)
      name = node.name
      if SENDS.include?(name) && (first = args.first).is_a?(Prism::SymbolNode) || first.is_a?(Prism::StringNode)
        used << first
        name = first.unescaped.to_sym
        args = args.drop(1)
      end
      return nil if CLOSED.include?(name) && args.any?
      return code(node, name, args, place.frame) if CODE.include?(name)
      return all(args, place.frame) if (name == :new && constant?(node.receiver, :Struct)) || (name == :define && constant?(node.receiver, :Data))
      return [] if @defs.include?(name) && !HELD.include?(name.to_s) && !on_a_constant?(node)
      return states(args, place.frame) if name == :enum
      return loaded?(node, args, place.frame) ? [] : nil if name == :load && (node.receiver.nil? || constant?(node.receiver, :Kernel))
      return all(args.take(1), place.frame) if FIRST.include?(name) || (name == :expect && node.receiver)
      return all(args, place.frame) if ALL.include?(name)
      return all(args, place.frame, macro: true) if macro?(node, place.frame)
      return [] unless node.receiver.nil? && args.any? && !PLAIN.include?(name) && on_a_class?(place.frame, place.path)
      given = all(args, place.frame, macro: true)
      (given.nil? || given.any? { _1.include?(HOLE) || @built.include?(_1) }) && Libraries.definer?(name.to_s) ? given : []
    end

    # `Order.scope(name)` runs the library's macro, though some other class of
    # the project has a method `scope`.
    # @rbs node: Prism::CallNode
    def on_a_constant?(node) #: bool
      node.receiver.is_a?(Prism::ConstantReadNode) || node.receiver.is_a?(Prism::ConstantPathNode)
    end

    # Whether the file that a `load` runs is one of the project's Ruby files:
    # a file of any name runs as code there.
    # @rbs node: Prism::CallNode
    # @rbs args: Array[Prism::Node]
    # @rbs frame: Frame?
    def loaded?(node, args, frame) #: bool
      return true if args.empty? || node.slice.include?("Gem.bin_path") || node.slice.include?("Gem.activate_bin_path")
      last = nil #: Prism::StringNode?
      args.fetch(0).breadth_first_search { |one| last = one if one.is_a?(Prism::StringNode) && !one.unescaped.empty?; false }
      file = last&.unescaped.to_s.sub(%r{\A[./]+}, "")
      !file.empty? && @source.ruby_paths.any? { _1 == file || _1.end_with?("/#{file}") }
    end

    # The states of an enum: a method for each, beside the name.
    # @rbs args: Array[Prism::Node]
    # @rbs frame: Frame?
    def states(args, frame) #: Array[String]?
      plain = args.reject { _1.is_a?(Prism::KeywordHashNode) }
      found = all(plain.take(1), frame) or return nil
      lists = plain.drop(1)
      if lists.empty? && (pairs = args.last).is_a?(Prism::KeywordHashNode)
        lists = pairs.elements.map { |one| one.is_a?(Prism::AssocNode) && one.key.slice.match?(/\A_?(?:prefix|suffix|scopes|default|validate|instance_methods):/) ? nil : one }.compact
        lists = lists.map { |one| one.is_a?(Prism::AssocNode) && plain.empty? ? one.value : one }
      end
      lists.each do |one|
        values = one.is_a?(Prism::AssocNode) ? shown(one.key, frame) : list(one, frame, keys: true)
        found.concat(values || (return nil))
      end
      found
    end

    # @rbs node: Prism::Node?
    # @rbs name: Symbol
    def constant?(node, name) #: bool
      (node.is_a?(Prism::ConstantReadNode) || node.is_a?(Prism::ConstantPathNode)) && node.name == name
    end

    # A call on self in a class body of a method that the project does not
    # define: a macro of a library, which may define what it is handed.
    # @rbs node: Prism::CallNode
    # @rbs frame: Frame?
    def macro?(node, frame) #: bool
      return false unless node.receiver.nil? && !PLAIN.include?(node.name)
      frame = frame.outer while frame && frame.node.is_a?(Prism::BlockNode) && (WALKS + OPENS).include?(frame.call&.name)
      call = frame&.call
      return true if call && call.name == :new && %w[Class Module Struct].include?(call.receiver&.slice.to_s.delete_prefix("::"))
      !frame.nil? && (frame.node.is_a?(Prism::ClassNode) || frame.node.is_a?(Prism::ModuleNode) || frame.node.is_a?(Prism::SingletonClassNode))
    end

    # Whether self is a class where the code stands, as in a `def self.`, in a
    # method of a module that classes are extended with, or in a block of a
    # class body. Most calls there, such as `where(name)`, define nothing, so
    # the library's own text is asked.
    # @rbs frame: Frame?
    # @rbs path: String
    def on_a_class?(frame, path) #: bool
      inside = nil #: Prism::DefNode?
      while frame
        node = frame.node
        case node
        when Prism::DefNode
          return true if node.receiver
          inside ||= node
        when Prism::SingletonClassNode then return true
        when Prism::ClassNode then return inside.nil?
        when Prism::ModuleNode then return inside.nil? || node.name == :ClassMethods || @extended.include?(node.name)
        when Prism::BlockNode
          call = frame.call
          return true if inside && call&.name == :class_methods
          # A project's own `test` may run its block on the class.
          if inside.nil? && call && call.receiver.nil? && TESTS.include?(call.name) && !@tests.include?(call.name)
            return false if path.match?(%r{(?:\A|/)(?:test|spec|features)/|_(?:test|spec)\.rb\z})
          end
        end
        frame = frame.outer
      end
      false
    end

    # @rbs args: Array[Prism::Node]
    # @rbs frame: Frame?
    # @rbs macro: bool -- whether a value that is no text may stand there
    def all(args, frame, macro: false) #: Array[String]?
      found = [] #: Array[String]
      args.each do |arg|
        next if arg.is_a?(Prism::KeywordHashNode) || no_name?(arg)
        next if macro && constant_of_no_text?(arg)
        found.concat((arg.is_a?(Prism::SplatNode) ? list(arg.expression, frame) : shown(arg, frame) || (list(arg, frame) if arg.is_a?(Prism::ArrayNode))) || (return nil))
      end
      found
    end

    # A class, a module, or a constant of a library.
    # @rbs node: Prism::Node
    def constant_of_no_text?(node) #: bool
      (node.is_a?(Prism::ConstantReadNode) || node.is_a?(Prism::ConstantPathNode)) && !@constants.key?(node.name || :"")
    end

    # @rbs node: Prism::Node
    def no_name?(node) #: bool
      case node
      when Prism::IntegerNode, Prism::FloatNode, Prism::TrueNode, Prism::FalseNode, Prism::NilNode, Prism::LambdaNode, Prism::RegularExpressionNode, Prism::SelfNode then true
      else false
      end
    end

    # The names in a text that runs as code. Its plain words are the caller's
    # to look for; a hole that stands alone may hold a whole def.
    # @rbs node: Prism::CallNode
    # @rbs name: Symbol
    # @rbs args: Array[Prism::Node]
    # @rbs frame: Frame?
    def code(node, name, args, frame) #: Array[String]?
      text = args.first
      return name == :eval ? nil : [] unless text
      texts = shown(text, frame) or return nil
      found = texts.flat_map { |one| one.b.scan(/[\w\0]+[?!=]?/n).map(&:to_s) }.uniq
      @built.merge(found) unless text.is_a?(Prism::StringNode)
      found.any? { _1.include?(HOLE) && _1.delete(HOLE).empty? } ? nil : found
    end

    # Each text a node may be, with a hole for a part that is not shown, or
    # nil where nothing of it is.
    # @rbs node: Prism::Node?
    # @rbs frame: Frame?
    def shown(node, frame) #: Array[String]?
      case node
      when Prism::SymbolNode, Prism::StringNode then [node.unescaped]
      when Prism::InterpolatedStringNode, Prism::InterpolatedSymbolNode then parts(node.parts, frame)
      when Prism::ParenthesesNode then shown(node.body, frame)
      when Prism::StatementsNode then node.body.size == 1 ? shown(node.body.first, frame) : nil
      when Prism::ConstantReadNode, Prism::ConstantPathNode then constant(node.name) { |value, at| shown(value, at) }
      when Prism::CallNode then NAME.include?(node.name) && node.arguments.nil? && node.receiver ? shown(node.receiver, frame) : nil
      when Prism::OrNode then both(shown(node.left, frame), shown(node.right, frame))
      when Prism::IfNode
        other = node.subsequent
        other.is_a?(Prism::ElseNode) ? both(shown(node.statements, frame), shown(other.statements, frame)) : nil
      when Prism::LocalVariableReadNode then local(node.name, node.depth, frame)
      when Prism::ItLocalVariableReadNode then walked(frame, :it, 0, 1)
      when Prism::ImplicitNode then shown(node.value, frame)
      end
    end

    # @rbs one: Array[String]?
    # @rbs other: Array[String]?
    def both(one, other) #: Array[String]?
      one && other ? one | other : nil
    end

    # @rbs parts: Array[Prism::Node]
    # @rbs frame: Frame?
    def parts(parts, frame) #: Array[String]?
      found = [""]
      parts.each do |part|
        values = part.is_a?(Prism::EmbeddedStatementsNode) ? shown(part.statements, frame) || [HOLE] : shown(part, frame) || [HOLE]
        found = found.product(values).map(&:join)
        return nil if found.size > MOST
      end
      # No text holds such a name whole, so the search for the word misses it.
      @built.merge(found)
      found.uniq
    end

    # The texts that a list, or the keys of a hash, holds.
    # @rbs node: Prism::Node?
    # @rbs frame: Frame?
    # @rbs keys: bool? -- of a hash: its keys, its values, or both
    def list(node, frame, keys: nil) #: Array[String]?
      case node
      when Prism::ArrayNode
        found = [] #: Array[String]
        node.elements.each do |one|
          next if no_name?(one)
          values = case one
                   when Prism::ArrayNode, Prism::HashNode then list(one, frame)
                   when Prism::SplatNode then list(one.expression, frame)
                   else shown(one, frame)
                   end
          found.concat(values || (return nil))
        end
        found.uniq
      when Prism::HashNode
        found = [] #: Array[String]
        node.elements.each do |pair|
          return nil unless pair.is_a?(Prism::AssocNode)
          found.concat(shown(pair.key, frame) || (return nil)) unless keys == false
          found.concat(shown(pair.value, frame) || list(pair.value, frame) || (return nil)) unless keys || no_name?(pair.value)
        end
        found.uniq
      when Prism::ParenthesesNode then list(node.body, frame, keys: keys)
      when Prism::StatementsNode then node.body.size == 1 ? list(node.body.first, frame, keys: keys) : nil
      when Prism::ConstantReadNode, Prism::ConstantPathNode then constant(node.name) { |value, at| list(value, at, keys: keys) }
      when Prism::CallNode
        args = Array(node.arguments&.arguments)
        return both(list(node.receiver, frame, keys: keys), list(args.first, frame, keys: keys)) if %i[+ |].include?(node.name) && args.size == 1
        return list(node.receiver, frame, keys: true) if node.name == :keys && node.receiver
        SAME.include?(node.name) && node.receiver && plain_block?(node.block) ? list(node.receiver, frame, keys: keys) : nil
      when Prism::LocalVariableReadNode
        writes(node.name, node.depth, frame) { |value, at| list(value, at, keys: keys) }
      end
    end

    # `select { ... }` keeps elements, `to_h { ... }` makes others.
    # @rbs block: Prism::Node?
    def plain_block?(block) #: bool
      block.nil? || (block.is_a?(Prism::BlockArgumentNode) && (one = block.expression).is_a?(Prism::SymbolNode) && one.unescaped == "itself")
    end

    # An alias can change a string without ever naming its owner. Freezing
    # the array leaves that possible, so check each element as well.
    # @rbs node: Prism::Node?
    def immutable?(node) #: bool
      case node
      when Prism::SymbolNode, Prism::IntegerNode, Prism::FloatNode, Prism::TrueNode, Prism::FalseNode, Prism::NilNode
        true
      when Prism::CallNode
        return false unless node.name == :freeze && node.arguments.nil? && node.block.nil?
        case value = node.receiver
        when Prism::StringNode then true
        when Prism::ArrayNode then value.elements.all? { immutable?(_1) }
        when Prism::HashNode
          value.elements.all? { |pair| pair.is_a?(Prism::AssocNode) && immutable?(pair.key) && immutable?(pair.value) }
        else false
        end
      else false
      end
    end

    # What a constant that one place writes and none changes holds.
    # @rbs name: Symbol?
    # @rbs &block: (Prism::Node, Frame?) -> Array[String]?
    def constant(name, &block) #: Array[String]?
      return nil unless name
      written = @constants[name]
      return nil unless written&.size == 1
      changed = @calls.any? do |call, places|
        next false unless change?(call)
        places.any? do |place|
          node = place.node
          walk = place.frame&.call
          (constant?(node.receiver, name) || (walk.is_a?(Prism::CallNode) && constant?(walk.receiver, name) && !node.receiver.nil?))
        end
      end
      return nil if changed
      value, frame = written.fetch(0)
      return nil unless immutable?(value)
      busy(value, name) { block.call(value, frame) }
    end

    # Ends a search that comes back to where it is.
    # @rbs node: Prism::Node
    # @rbs name: Symbol
    # @rbs &block: () -> Array[String]?
    def busy(node, name, &block) #: Array[String]?
      return nil if @busy.any? { |one, word| one.equal?(node) && word == name }
      @busy << [node, name]
      begin
        block.call
      ensure
        @busy.pop
      end
    end

    # @rbs name: Symbol
    # @rbs depth: Integer
    # @rbs frame: Frame?
    def local(name, depth, frame) #: Array[String]?
      at = frame
      depth.times { at = at&.outer }
      return nil unless at
      return walked(at, name, name.to_s.delete_prefix("_").to_i - 1, at.node.is_a?(Prism::BlockNode) && at.node.parameters.is_a?(Prism::NumberedParametersNode) ? at.node.parameters.maximum : 1) if name.match?(/\A_[1-9]\z/)
      own = own_writes(at.node, name)
      given = parameter(at, name)
      return writes(name, 0, at) { |value, inner| shown(value, inner) } if given == :none
      own.empty? && given.is_a?(Array) && !changed?(at.node, name) ? given : nil
    end

    # What plain writes of a local give it, all in the frame's own code.
    # @rbs name: Symbol
    # @rbs depth: Integer
    # @rbs frame: Frame?
    # @rbs &block: (Prism::Node, Frame?) -> Array[String]?
    def writes(name, depth, frame, &block) #: Array[String]?
      at = frame
      depth.times { at = at&.outer }
      return nil unless at && parameter(at, name) == :none
      nodes = own_writes(at.node, name)
      return nil unless nodes.size == 1 && (node = nodes.first).is_a?(Prism::LocalVariableWriteNode)
      return nil unless immutable?(node.value)
      changed?(at.node, name) ? nil : busy(node, name) { block.call(node.value, at) }
    end

    # Whether code changes the object a local holds, or gives it a second name.
    # @rbs node: Prism::Node
    # @rbs name: Symbol
    def changed?(node, name) #: bool
      found = node.breadth_first_search do |one|
        case one
        when Prism::CallNode then change?(one.name) && read?(one.receiver, name)
        when Prism::LocalVariableWriteNode, Prism::InstanceVariableWriteNode then read?(one.value, name)
        else false
        end
      end
      !found.nil?
    end

    # @rbs name: Symbol
    def change?(name) #: bool
      CHANGES.include?(name) || (name.end_with?("!") && name != :!)
    end

    # @rbs node: Prism::Node?
    # @rbs name: Symbol
    def read?(node, name) #: bool
      node.is_a?(Prism::LocalVariableReadNode) && node.name == name
    end

    # Each write of a local in a node, of any kind.
    # @rbs node: Prism::Node
    # @rbs name: Symbol
    def own_writes(node, name) #: Array[Prism::Node]
      found = [] #: Array[Prism::Node]
      node.breadth_first_search do |one|
        case one
        when Prism::LocalVariableWriteNode, Prism::LocalVariableTargetNode, Prism::LocalVariableOrWriteNode, Prism::LocalVariableAndWriteNode, Prism::LocalVariableOperatorWriteNode
          found << one if one.name == name
        end
        false
      end
      found
    end

    # What a parameter of a frame may be: its texts, nil where they are not
    # shown, or :none where the frame has no such parameter.
    # @rbs frame: Frame
    # @rbs name: Symbol
    def parameter(frame, name) #: Array[String] | :none | nil
      node = frame.node
      case node
      when Prism::DefNode then node.parameters ? handed(node, node.parameters, name) : :none
      when Prism::BlockNode
        list = node.parameters
        return :none unless list.is_a?(Prism::BlockParametersNode)
        inner = list.parameters or return :none
        found = :none #: Array[String] | :none | nil
        inner.requireds.each_with_index do |one, index|
          found = walked(frame, name, index, inner.requireds.size) if one.is_a?(Prism::RequiredParameterNode) && one.name == name
          found = walked(frame, name, nil, 1) if one.is_a?(Prism::MultiTargetNode) && named?(one, name)
        end
        found = nil if found == :none && named?(inner, name)
        found
      when Prism::LambdaNode then node.parameters && named?(node.parameters, name) ? nil : :none
      else :none
      end
    end

    # @rbs node: Prism::Node
    # @rbs name: Symbol
    def named?(node, name) #: bool
      !node.breadth_first_search { |one| one.respond_to?(:name) && one.public_send(:name) == name }.nil?
    end

    # What a block is handed at a place by a call that walks a list.
    # @rbs frame: Frame?
    # @rbs name: Symbol
    # @rbs index: Integer?
    # @rbs count: Integer
    def walked(frame, name, index, count) #: Array[String]?
      call = frame&.call or return nil
      # Another use can change a yielded string, even through a helper we
      # cannot inspect. This applies to named, numbered and implicit parameters.
      reads = 0
      frame.node.breadth_first_search do |one|
        reads += 1 if read?(one, name) || (name == :it && one.is_a?(Prism::ItLocalVariableReadNode))
        reads > 1
      end
      return nil unless reads == 1
      outer = frame.outer
      return shown(call.receiver, outer) if %i[then yield_self tap].include?(call.name)
      return list(call.receiver, outer, keys: true) if call.name == :each_key
      return list(call.receiver, outer, keys: false) if call.name == :each_value
      return nil unless WALKS.include?(call.name) && call.receiver
      # Only the first parameter comes from the collection. The accumulator
      # can change on each yield, and nil means we lost the parameter index.
      if call.name == :each_with_object
        return nil unless index == 0
        return list(call.receiver, outer)
      end
      return list(call.receiver, outer) if index != 0 || count < 2
      list(call.receiver, outer, keys: true)
    end

    # What every call of a method hands a parameter.
    # @rbs node: Prism::DefNode
    # @rbs list: Prism::ParametersNode
    # @rbs name: Symbol
    def handed(node, list, name) #: Array[String] | :none | nil
      return :none unless named?(list, name)
      method = node.name
      return nil if @supers.include?(method) || @words.include?(method.to_s) || Libraries.spelled(method.to_s) || in_template?(method.to_s)
      index = list.requireds.index { _1.is_a?(Prism::RequiredParameterNode) && _1.name == name }
      keyword = list.keywords.find { _1.name == name }
      return nil unless index || keyword
      busy(node, name) do
        found = [] #: Array[String]
        (@calls[method] || []).each do |place|
          call = place.node
          args = Array(call.arguments&.arguments)
          value = index ? args[index] : keyword_of(args.last, name)
          return nil if args.any? { _1.is_a?(Prism::SplatNode) || _1.is_a?(Prism::ForwardingArgumentsNode) }
          value ||= keyword.value if keyword.is_a?(Prism::OptionalKeywordParameterNode)
          return nil unless immutable?(value)
          found.concat(shown(value, place.frame) || (return nil))
        end
        found.uniq
      end
    end

    # @rbs node: Prism::Node?
    # @rbs name: Symbol
    def keyword_of(node, name) #: Prism::Node?
      return nil unless node.is_a?(Prism::KeywordHashNode)
      node.elements.each do |pair|
        next unless pair.is_a?(Prism::AssocNode)
        key = pair.key
        return pair.value if key.is_a?(Prism::SymbolNode) && key.unescaped == name.to_s
      end
      nil
    end

    # @rbs name: String
    def in_template?(name) #: bool
      @source.template_paths.any? { @source.text(_1).include?(name) }
    end
  end
end
