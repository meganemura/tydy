# frozen_string_literal: true
# rbs_inline: enabled

require "set"
require "prism"
require_relative "answer_classes"
require_relative "replaced_bodies"

module Tydy
  # The keys by which a test reads the parsed answer of a request and compares
  # what stands there:
  #
  #     page = response.parsed_body["page"]
  #     assert_equal 6, page["word_count"]
  #
  # Such a key names a part of an answer and reaches no query, though it may
  # spell an attribute. A `[]` runs code that gets the key where its receiver
  # is a proc, a hash with a default block, or an object of the project, so
  # this is an allowlist by where the receiver comes from: an answer that Rails
  # parsed holds plain data as long as nobody puts anything else into it.
  #
  # So the test itself may do nothing with the answer or a part of it but
  # compare it with literals or ask it one of READS, and no code that it could
  # run may name `parsed_body`: none outside the tests but a def of another
  # class of tests, which no text names again. Each test has an answer of its
  # own, so what another test does to its answer says nothing here. Add a use
  # that is known to change nothing, never a way to change it.
  #
  # Only a class written below ActionDispatch::IntegrationTest counts. Its
  # `response` is the one of its session, which a variable of the test cannot
  # replace. AnswerClasses asks for what parses the answer and holds it.
  class AnswerKeys
    # @rbs @source: Source
    # @rbs @plain: bool?
    # @rbs @named: Hash[Symbol, Integer]?

    # Minitest's own, and Rails' beside them, that compare a value and keep none.
    COMPARES = %w[assert refute assert_equal refute_equal assert_not_equal assert_nil refute_nil assert_not_nil assert_empty refute_empty assert_not_empty].freeze #: Array[String]
    # What a string, a list, or a hash answers about itself.
    READS = %i[start_with? end_with? include? key? length size empty? nil? present? blank?].to_set.freeze #: Set[Symbol]
    # What a test asks a response beside its parsed body.
    ASKED = %i[parsed_body status code body media_type].to_set.freeze #: Set[Symbol]
    # What would make the answer, or the way to it, something else.
    NAMES = (%w[[] response parsed_body decode register_encoder binding local_variable_set] + COMPARES).freeze #: Array[String]
    # The answer by its name, another response in its place, and the ways from
    # a block to the locals around it.
    SPELLED = /parsed_body|register_encoder|response_parser|integration_session|@encoders|local_variable_set|TestResponse|Integration::Session|\.binding\b|\A(?:binding|eval|@response|response=)\z/ #: Regexp
    # What could run a name or a text that the test does not show.
    RUNS = /eval\z|\A(?:binding|send|public_send|__send__|method|instance_exec)\z/ #: Regexp
    VARIABLES = %i[instance_variable_get instance_variable_set].to_set.freeze #: Set[Symbol]
    # A word alone, which is no query.
    BARE = /\A[[:alpha:]_]\w*\z/ #: Regexp
    LITERALS = [Prism::IntegerNode, Prism::FloatNode, Prism::StringNode, Prism::SymbolNode, Prism::TrueNode, Prism::FalseNode, Prism::NilNode].freeze #: Array[singleton(Prism::Node)]
    SUPERCLASS = /\A(?:::)?ActionDispatch::IntegrationTest\z/ #: Regexp
    # The nodes around a test that stands in the body of its class.
    BODIES = [Prism::ProgramNode, Prism::StatementsNode, Prism::ClassNode, Prism::ModuleNode].freeze #: Array[singleton(Prism::Node)]
    OPENERS = [Prism::DefNode, Prism::ClassNode, Prism::ModuleNode, Prism::SingletonClassNode].freeze #: Array[singleton(Prism::Node)]

    # @rbs source: Source
    def initialize(source) #: void
      @source = source
      @plain = nil
      @named = nil
    end

    # The literals that are such keys in a tree, by identity.
    # @rbs tree: Prism::Node
    def in_tree(tree) #: Set[Prism::Node]
      found = Set.new.compare_by_identity #: Set[Prism::Node]
      tests(tree).each do |body, around|
        next unless around&.superclass&.slice&.match?(SUPERCLASS)
        each = keys(body)
        found.merge(each) if !each.empty? && plain? && !(apart?(around) && reaches?(around, whole: true))
      end
      found
    end

    private

    # The bodies of the tests that stand in the body of a class, each with
    # that class.
    # @rbs tree: Prism::Node
    def tests(tree) #: Array[[Prism::Node, Prism::ClassNode?]]
      found = [] #: Array[[Prism::Node, Prism::ClassNode?]]
      waiting = [[tree, nil]] #: Array[[Prism::Node, Prism::ClassNode?]]
      while (node, around = waiting.shift)
        around = node if node.is_a?(Prism::ClassNode)
        around = nil if node.is_a?(Prism::ModuleNode)
        if (body = test_body(node)) then found << [body, around]
        elsif BODIES.include?(node.class) then waiting.concat(node.compact_child_nodes.map { [_1, around] })
        end
      end
      found
    end

    # @rbs node: Prism::Node
    def test_body(node) #: Prism::Node?
      case node
      when Prism::DefNode then node.body if node.receiver.nil? && node.parameters.nil? && node.name.start_with?("test_")
      when Prism::CallNode
        block = node.block
        block.body if node.name == :test && node.receiver.nil? && block.is_a?(Prism::BlockNode) && block.parameters.nil?
      end
    end

    # The keys of a test's comparisons, none where the test may change the
    # answer.
    # @rbs body: Prism::Node
    def keys(body) #: Array[Prism::Node]
      above = {} #: Hash[Prism::Node, Prism::Node]
      above.compare_by_identity
      nodes = [body] #: Array[Prism::Node]
      waiting = [body] #: Array[Prism::Node]
      while (node = waiting.shift)
        node.compact_child_nodes.each do |child|
          above[child] = node
          nodes << child
          waiting << child
        end
      end
      return [] if nodes.any? { |each| OPENERS.include?(each.class) || (spells?(each) && !answer?(each)) || (each.is_a?(Prism::CallNode) && each.name.match?(RUNS)) }
      return [] unless nodes.all? { |each| !response?(each) || asked?(above[each], each) }

      names = locals(nodes, above)
      parts = nodes.select { part?(_1, names) }
      return [] unless parts.all? { |each| harmless?(each, above, names) }

      parts.filter_map { |each| key(each) }
    end

    # @rbs node: Prism::Node
    def response?(node) #: bool
      node.is_a?(Prism::CallNode) && node.name == :response
    end

    # @rbs above: Prism::Node?
    # @rbs node: Prism::Node
    def asked?(above, node) #: bool
      above.is_a?(Prism::CallNode) && above.receiver.equal?(node) && ASKED.include?(above.name) && above.arguments.nil? && above.block.nil?
    end

    # `response.parsed_body`, on the test's own response.
    # @rbs node: Prism::Node
    def answer?(node) #: bool
      return false unless node.is_a?(Prism::CallNode) && node.name == :parsed_body && node.arguments.nil? && node.block.nil?
      on = node.receiver
      on.is_a?(Prism::CallNode) && on.name == :response && on.receiver.nil? && on.arguments.nil? && on.block.nil?
    end

    # The answer, a local that holds a part of it, or a part by a literal key.
    # @rbs node: Prism::Node
    # @rbs names: Set[Symbol]
    def part?(node, names) #: bool
      loop do
        return true if answer?(node)
        return names.include?(node.name) if node.is_a?(Prism::LocalVariableReadNode)
        return false unless node.is_a?(Prism::CallNode) && node.name == :[] && node.block.nil?
        given = Array(node.arguments&.arguments)
        on = node.receiver
        return false unless on && given.size == 1 && LITERALS.include?(given.first.class)
        node = on
      end
    end

    # The locals that hold nothing but such parts. Whatever else gives a local
    # of the name a value, as a parameter of a block does, takes it away.
    # @rbs nodes: Array[Prism::Node]
    # @rbs above: Hash[Prism::Node, Prism::Node]
    def locals(nodes, above) #: Set[Symbol]
      written = {} #: Hash[Symbol, Array[Prism::Node?]]
      nodes.each do |node|
        case node
        when Prism::LocalVariableReadNode, Prism::CallNode then next
        when Prism::LocalVariableWriteNode then (written[node.name] ||= []) << node.value
        when Prism::LocalVariableTargetNode
          from = above[node]
          (written[node.name] ||= []) << (from.is_a?(Prism::MultiWriteNode) ? from.value : nil)
        else
          name = node.respond_to?(:name) ? node.public_send(:name) : nil
          (written[name] ||= []) << nil if name.is_a?(Symbol)
        end
      end
      names = Set.new #: Set[Symbol]
      loop do
        more = written.select { |name, values| !names.include?(name) && values.all? { |value| value && part?(value, names) } }.keys
        return names if more.empty?
        names.merge(more)
      end
    end

    # Whether what stands around a part neither changes it nor hands it on.
    # @rbs node: Prism::Node
    # @rbs above: Hash[Prism::Node, Prism::Node]
    # @rbs names: Set[Symbol]
    def harmless?(node, above, names) #: bool
      case around = above[node]
      when Prism::LocalVariableWriteNode then names.include?(around.name)
      when Prism::MultiWriteNode
        around.rest.nil? && around.rights.empty? && around.lefts.all? { |left| left.is_a?(Prism::LocalVariableTargetNode) && names.include?(left.name) }
      when Prism::CallNode
        around.block.nil? && (part?(around, names) || (READS.include?(around.name) && literals?(around.arguments)))
      when Prism::ArgumentsNode then compares?(above[around], names)
      else false
      end
    end

    # @rbs arguments: Prism::ArgumentsNode?
    def literals?(arguments) = Array(arguments&.arguments).all? { LITERALS.include?(_1.class) } #: bool

    # Whether a call compares parts with literals alone, since an object of
    # the project would get the part in a `==` of its own.
    # @rbs node: Prism::Node?
    # @rbs names: Set[Symbol]
    def compares?(node, names) #: bool
      node.is_a?(Prism::CallNode) && node.receiver.nil? && node.block.nil? && COMPARES.include?(node.name.to_s) &&
        Array(node.arguments&.arguments).all? { |each| LITERALS.include?(each.class) || part?(each, names) }
    end

    # The literal key by which a part is read, where it is a word alone.
    # @rbs part: Prism::Node
    def key(part) #: Prism::Node?
      return unless part.is_a?(Prism::CallNode) && part.name == :[]
      literal = part.arguments&.arguments&.first
      literal if (literal.is_a?(Prism::StringNode) || literal.is_a?(Prism::SymbolNode)) && literal.unescaped.scrub.match?(BARE)
    end

    # Whether no code outside a test reaches a parsed answer, and no text
    # gives one of the methods on the way another body.
    def plain? #: bool
      known = @plain
      return known unless known.nil?
      @plain = (@source.template_paths + @source.other_paths.grep_v(/\.(?:rbs|md|txt)\z/)).none? { |path| @source.text(path).scrub.match?(SPELLED) } &&
        @source.ruby_paths.none? { |path| reaches?(@source.tree(path).value) } &&
        !ReplacedBodies.new(@source, NAMES, alone: true).any? && AnswerClasses.new(@source).untouched?
    end

    # Whether the code of a tree outside its tests names what leads to a parsed
    # answer, or to the locals of a test. A test may name the answer, and so
    # may a class of tests that stands apart, unless the whole of it is asked.
    # @rbs tree: Prism::Node
    # @rbs whole: bool
    def reaches?(tree, whole: false) #: bool
      bodies = Set.new.compare_by_identity #: Set[Prism::Node]
      bodies.merge(tests(tree).map(&:first))
      waiting = [[tree, false, false]] #: Array[[Prism::Node, bool, bool]]
      while (node, tested, alone = waiting.shift)
        alone = !whole && apart?(node) if node.is_a?(Prism::ClassNode)
        alone = false if node.is_a?(Prism::ModuleNode) || node.is_a?(Prism::SingletonClassNode)
        tested = true if bodies.include?(node)
        tested = false if OPENERS.include?(node.class)
        return true if spells?(node) && !((tested || alone) && answer?(node))
        waiting.concat(node.compact_child_nodes.map { [_1, tested, alone] })
      end
      false
    end

    # Whether a class of tests is named by nothing but its own statement, so
    # no other test inherits its methods.
    # @rbs node: Prism::ClassNode
    def apart?(node) #: bool
      node.superclass&.slice.to_s.match?(SUPERCLASS) && named[node.name] == 1
    end

    # How often the texts name each constant, by its last name, in any way.
    def named #: Hash[Symbol, Integer]
      @named ||= @source.ruby_paths.each_with_object(Hash.new(0)) do |path, counts|
        waiting = [@source.tree(path).value] #: Array[Prism::Node]
        while (node = waiting.shift)
          case node
          when Prism::ConstantReadNode, Prism::ConstantPathNode, Prism::ConstantTargetNode, Prism::ConstantPathTargetNode, Prism::ConstantWriteNode
            counts[node.name] += 1 if node.name
          when Prism::SymbolNode, Prism::StringNode then node.unescaped.scrub.scan(/[A-Z]\w*/) { |word| counts[word.to_s.to_sym] += 1 }
          end
          waiting.concat(node.compact_child_nodes)
        end
      end
    end

    # Whether a node names a parsed answer or a way to the variables that hold
    # one.
    # @rbs node: Prism::Node
    def spells?(node) #: bool
      case node
      when Prism::SymbolNode, Prism::StringNode, Prism::XStringNode then node.unescaped.scrub.match?(SPELLED)
      when Prism::InstanceVariableReadNode then node.name == :@parsed_body
      when Prism::InstanceVariableWriteNode, Prism::InstanceVariableTargetNode,
           Prism::InstanceVariableOrWriteNode, Prism::InstanceVariableAndWriteNode, Prism::InstanceVariableOperatorWriteNode, Prism::CallTargetNode
        node.name.match?(SPELLED)
      when Prism::DefNode then node.name.match?(SPELLED)
      when Prism::ConstantReadNode then node.name == :TestResponse
      when Prism::ConstantPathNode then node.slice.match?(SPELLED)
      when Prism::CallNode
        return true if node.name.match?(SPELLED)
        # A variable by a name that the text does not show may be the answer's.
        given = node.arguments&.arguments&.first
        VARIABLES.include?(node.name) && !node.receiver.nil? && !node.receiver.is_a?(Prism::SelfNode) && !given.is_a?(Prism::SymbolNode) && !given.is_a?(Prism::StringNode)
      else false
      end
    end
  end
end
