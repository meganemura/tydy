# frozen_string_literal: true
# rbs_inline: enabled

require "prism"

module Tydy
  # Whether the receiver of a call stands on a local whose type the checker
  # may have wrong. Steep and scarp keep the type of a local's first write
  # past a write in a block, a lambda, a loop, or a rescue, and report
  # nothing, so in `one = Pen.new; list.each { one = Cup.new }; one.label`
  # the call is typed on Pen and may run on Cup.
  #
  # It lists the nodes through which a write is followed, and any other
  # counts as one that hides it. A local with a hidden write is as the
  # checker says only where each write gives one of the classes that the
  # checker saw. It knows the calls of one file and its tree, and trusts the
  # signatures: what a method returns or an instance variable holds is theirs
  # to say.
  class RewrittenLocals
    # A write that the checker's type of a local leaves out. only_nil says
    # that the write gives nil and no other object.
    Found = Data.define(
      :name, #: String
      :line, #: Integer
      :only_nil #: bool
    )

    # A write of a local: the value's node, nil where the text shows none,
    # and the nodes from the scope of the local down to the write.
    Write = Data.define(
      :node, #: Prism::Node
      :value, #: Prism::Node?
      :above #: Array[Prism::Node]
    )

    SCOPES = [Prism::ProgramNode, Prism::DefNode, Prism::ClassNode, Prism::ModuleNode, Prism::SingletonClassNode, Prism::BlockNode, Prism::LambdaNode].freeze #: Array[singleton(Prism::Node)]
    CLOSURES = [Prism::BlockNode, Prism::LambdaNode].freeze #: Array[singleton(Prism::Node)]
    LOOPS = [Prism::WhileNode, Prism::UntilNode, Prism::ForNode].freeze #: Array[singleton(Prism::Node)]

    # The nodes through which both checkers follow a write. A `begin` counts
    # where it has no clause.
    FOLLOWED = [
      Prism::StatementsNode, Prism::ParenthesesNode, Prism::ArgumentsNode, Prism::CallNode, Prism::ReturnNode,
      Prism::IfNode, Prism::UnlessNode, Prism::ElseNode, Prism::AndNode, Prism::OrNode, Prism::CaseNode, Prism::WhenNode,
      Prism::ArrayNode, Prism::HashNode, Prism::KeywordHashNode, Prism::AssocNode,
      Prism::LocalVariableWriteNode, Prism::InstanceVariableWriteNode, Prism::MultiWriteNode
    ].freeze #: Array[singleton(Prism::Node)]
    # The assignments that may not run their right side, which both checkers
    # follow one of: scarp loses a write below a second one.
    SKIPPED = [
      Prism::LocalVariableOrWriteNode, Prism::LocalVariableAndWriteNode, Prism::IndexOrWriteNode, Prism::IndexAndWriteNode, Prism::CallOrWriteNode, Prism::CallAndWriteNode
    ].freeze #: Array[singleton(Prism::Node)]

    # The class of a literal.
    LITERALS = {
      Prism::NilNode => "nil", Prism::TrueNode => "bool", Prism::FalseNode => "bool",
      Prism::IntegerNode => "::Integer", Prism::FloatNode => "::Float", Prism::SymbolNode => "::Symbol", Prism::InterpolatedSymbolNode => "::Symbol",
      Prism::StringNode => "::String", Prism::InterpolatedStringNode => "::String", Prism::XStringNode => "::String", Prism::InterpolatedXStringNode => "::String",
      Prism::RegularExpressionNode => "::Regexp", Prism::InterpolatedRegularExpressionNode => "::Regexp",
      Prism::RangeNode => "::Range", Prism::LambdaNode => "::Proc"
    }.freeze #: Hash[singleton(Prism::Node), String]
    PLAIN = { "true" => "bool", "false" => "bool" }.freeze #: Hash[String, String]

    # @rbs @tree: Prism::Node
    # @rbs @calls: Hash[[Integer, Integer], Array[Calls::Call]]
    # @rbs @hierarchy: Hierarchy
    # @rbs @writes: Hash[[Integer, Symbol], Array[Write]]
    # @rbs @reads: Hash[Integer, Array[Prism::Node]]
    # @rbs @params: Hash[[Integer, Symbol], Prism::CallNode?] -- the parameters, with the call that gives a block its own
    # @rbs @nodes: Hash[[Integer, Integer], Array[Prism::CallNode]]

    # @rbs tree: Prism::Node
    # @rbs calls: Array[Calls::Call] -- the calls of the file
    # @rbs hierarchy: Hierarchy
    def initialize(tree, calls, hierarchy) #: void
      @tree = tree
      @calls = calls.group_by { [_1.line, _1.column] }
      @hierarchy = hierarchy
      @writes = {}
      @reads = {}
      @params = {}
      @nodes = {}
      walk(tree, [])
    end

    # The first write that the checker's type of the call's receiver may
    # leave out. One that gives an object is told before one that gives nil.
    # elements asks for what a list or a hash holds as well, for a call that
    # sends each of them a name.
    # @rbs call: Calls::Call
    # @rbs elements: bool
    def first(call, elements: false) #: Found?
      node = node_of(call) or return
      receiver = node.receiver or return
      found = [] #: Array[Found]
      seen = {} #: Hash[Integer, bool]
      direct = ungroup(receiver)
      if direct.is_a?(Prism::LocalVariableReadNode)
        seen[direct.object_id] = true
        found.concat(left_out(direct, members(call.receiver_type.to_s), inside: elements))
        origins(direct).each { chase(_1, found, seen) }
      else
        chase(receiver, found, seen)
      end
      found.find { !_1.only_nil } || found.first
    end

    private

    # @rbs node: Prism::Node
    # @rbs above: Array[Prism::Node]
    def walk(node, above) #: void
      note(node, above)
      inner = [*above, node]
      node.compact_child_nodes.each { walk(_1, inner) }
    end

    # @rbs node: Prism::Node
    # @rbs above: Array[Prism::Node]
    def note(node, above) #: void
      case node
      when Prism::LocalVariableReadNode then @reads[node.object_id] = above
      when Prism::LocalVariableWriteNode, Prism::LocalVariableOrWriteNode, Prism::LocalVariableAndWriteNode
        write(node, node.value, above)
      when Prism::LocalVariableOperatorWriteNode then write(node, node, above)
      when Prism::LocalVariableTargetNode then write(node, target_value(node, above), above)
      when Prism::CallNode
        (@nodes[[node.location.start_line, node.location.start_character_column]] ||= []) << node
        block = node.block
        parameters(block.parameters) { @params[[block.object_id, _1]] = node } if block.is_a?(Prism::BlockNode)
      when Prism::DefNode then parameters(node.parameters) { @params[[node.object_id, _1]] = nil }
      when Prism::LambdaNode then parameters(node.parameters) { @params[[node.object_id, _1]] = nil }
      end
    end

    # @rbs node: Prism::LocalVariableWriteNode | Prism::LocalVariableOrWriteNode | Prism::LocalVariableAndWriteNode | Prism::LocalVariableOperatorWriteNode | Prism::LocalVariableTargetNode
    # @rbs value: Prism::Node?
    # @rbs above: Array[Prism::Node]
    def write(node, value, above) #: void
      at = scope_at(above, node.depth) or return
      (@writes[[above.fetch(at).object_id, node.name]] ||= []) << Write.new(node: node, value: value, above: above[at..].to_a)
    end

    # Where the scope of a local stands among the nodes around it.
    # @rbs above: Array[Prism::Node]
    # @rbs depth: Integer
    def scope_at(above, depth) #: Integer?
      (above.size - 1).downto(0) do |index|
        next unless any_of?(SCOPES, above.fetch(index))
        return index if depth.zero?
        depth -= 1
      end
      nil
    end

    # What a place of `a, b = 1, 2` takes, where the text writes the list out.
    # @rbs node: Prism::Node
    # @rbs above: Array[Prism::Node]
    def target_value(node, above) #: Prism::Node?
      parent = above.last
      return unless parent.is_a?(Prism::MultiWriteNode)
      list = parent.value
      at = parent.lefts.index { _1.equal?(node) }
      return unless at && list.is_a?(Prism::ArrayNode) && list.elements.none? { _1.is_a?(Prism::SplatNode) }
      list.elements[at]
    end

    # The names that a def, a block, or a lambda takes its values by.
    # @rbs given: Prism::Node?
    # @rbs &named: (Symbol) -> void
    def parameters(given, &named) #: void
      case given
      when Prism::NumberedParametersNode then (1..given.maximum).each { named.call(:"_#{_1}") }
      when Prism::BlockParametersNode, Prism::ParametersNode
        pending = given.compact_child_nodes
        pending.each do |one|
          case one
          when Prism::RequiredParameterNode, Prism::OptionalParameterNode, Prism::RequiredKeywordParameterNode, Prism::OptionalKeywordParameterNode then named.call(one.name)
          when Prism::RestParameterNode, Prism::KeywordRestParameterNode, Prism::BlockParameterNode then (name = one.name) && named.call(name)
          else pending.concat(one.compact_child_nodes)
          end
        end
      end
    end

    # @rbs call: Calls::Call
    def node_of(call) #: Prism::CallNode?
      finish = call.data["end"]
      (@nodes[[call.line, call.column]] || []).find do |node|
        node.name.to_s == call.name && (finish.nil? || (finish["line"] == node.location.end_line && finish["column"] == node.location.end_character_column))
      end
    end

    # Every read below a node, and what the local of each was made of.
    # @rbs node: Prism::Node
    # @rbs found: Array[Found]
    # @rbs seen: Hash[Integer, bool]
    def chase(node, found, seen) #: void
      return if seen[node.object_id]
      seen[node.object_id] = true
      if node.is_a?(Prism::LocalVariableReadNode)
        found.concat(left_out(node, nil))
        origins(node).each { chase(_1, found, seen) }
      elsif node.is_a?(Prism::ItLocalVariableReadNode)
        (call = enclosing_call(node)) && chase(call, found, seen)
      end
      node.compact_child_nodes.each { chase(_1, found, seen) }
    end

    # The call whose block an `it` stands in.
    # @rbs node: Prism::Node
    def enclosing_call(node) #: Prism::Node?
      nearest = nil #: Prism::CallNode?
      @nodes.each_value do |list|
        list.each do |call|
          block = call.block
          next unless block.is_a?(Prism::BlockNode) && block.parameters.is_a?(Prism::ItParametersNode) && within?(node, block)
          nearest = call if nearest.nil? || within?(call, nearest)
        end
      end
      nearest&.receiver
    end

    # @rbs node: Prism::Node
    # @rbs around: Prism::Node
    def within?(node, around) #: bool
      node.location.start_offset >= around.location.start_offset && node.location.end_offset <= around.location.end_offset
    end

    # What gave the local its value: each write, or the call whose block
    # takes it.
    # @rbs read: Prism::LocalVariableReadNode
    def origins(read) #: Array[Prism::Node]
      key = key_of(read) or return []
      call = @params[key]
      values = (@writes[key] || []).filter_map { |one| one.value unless one.value.equal?(one.node) }
      call ? values + [call.receiver, call.arguments].compact : values
    end

    # @rbs read: Prism::LocalVariableReadNode
    def key_of(read) #: [Integer, Symbol]?
      above = @reads[read.object_id] or return
      at = scope_at(above, read.depth) or return
      [above.fetch(at).object_id, read.name]
    end

    # The writes that give the local another class than the checker saw at a
    # read. With no type at hand, the writes have to agree among themselves.
    # @rbs read: Prism::LocalVariableReadNode
    # @rbs types: Array[String]?
    # @rbs inside: bool -- whether what a list holds counts
    def left_out(read, types, inside: true) #: Array[Found]
      key = key_of(read) or return []
      writes = @writes[key] || []
      return [] if writes.empty? || followed_to?(read, writes)
      # The checker may keep the type of an earlier write here too.
      last = last_before(read, writes)
      writes = [last] if last && types
      given = writes.map { |one| [one, one.value && type_of(one.value, 0)] } #: Array[[Write, Array[String]?]]
      # A parameter has a type of its own, which no write here says.
      types ||= (given.filter_map { _2 }.find { |one| one != ["nil"] } || ["nil"] unless @params.key?(key)) || [] #: Array[String]
      given.filter_map do |one, held|
        left = held ? held.reject { |type| types.any? { covers?(_1, type, inside) } } : ["untyped"]
        next if left.empty?
        Found.new(name: read.name.to_s, line: one.node.location.start_line, only_nil: left == ["nil"])
      end
    end

    # Whether the checker followed what the local holds at the read: it
    # follows every write, and the read runs once or one write is all that
    # gives a value. A parameter holds one before any write.
    # @rbs read: Prism::LocalVariableReadNode
    # @rbs writes: Array[Write]
    def followed_to?(read, writes) #: bool
      above = @reads.fetch(read.object_id)
      own = above[(scope_at(above, read.depth) || 0) + 1..].to_a
      again = own.any? { any_of?(CLOSURES, _1) || again?(_1) }
      writes.all? { followed?(_1.above[1..].to_a) } && (!again || (writes.one? && !@params.key?(key_of(read))))
    end

    # The one write whose value the read gives, where a write stands before
    # the read in the statements around it and no other can come between.
    # @rbs read: Prism::LocalVariableReadNode
    # @rbs writes: Array[Write]
    def last_before(read, writes) #: Write?
      above = @reads.fetch(read.object_id)
      writes.find { last?(_1, read, above, writes) }
    end

    # @rbs nodes: Array[Prism::Node]
    def followed?(nodes) #: bool
      skipped, rest = nodes.partition { any_of?(SKIPPED, _1) }
      return false if skipped.size > 1 || skipped.any? { |node| (node.is_a?(Prism::CallOrWriteNode) || node.is_a?(Prism::CallAndWriteNode)) && node.safe_navigation? }
      rest.all? { |node| any_of?(FOLLOWED, node) || (node.is_a?(Prism::BeginNode) && node.rescue_clause.nil? && node.ensure_clause.nil?) }
    end

    # @rbs one: Write
    # @rbs read: Prism::LocalVariableReadNode
    # @rbs above: Array[Prism::Node]
    # @rbs writes: Array[Write]
    def last?(one, read, above, writes) #: bool
      list = one.above.last
      return false unless list.is_a?(Prism::StatementsNode) || (list.is_a?(Prism::RescueNode) && list.reference.equal?(one.node))
      at = above.index { _1.equal?(list) } or return false
      start = read.location.start_offset
      return false unless one.node.location.end_offset <= start
      inside = above[at + 1..].to_a
      later = inside.any? { any_of?(CLOSURES, _1) }
      again = inside.select { again?(_1) }
      writes.none? do |other|
        next false if other.equal?(one)
        place = other.node.location.start_offset
        between = place > one.node.location.start_offset && place < start
        closed = other.above[1..].to_a.any? { |node| any_of?(CLOSURES, node) && above.none? { |outer| outer.equal?(node) } }
        between || closed || (later && place > start) || again.any? { within?(other.node, _1) }
      end
    end

    # Whether the text below a node may run more than once: a loop, or a body
    # that a `retry` starts again.
    # @rbs node: Prism::Node
    def again?(node) #: bool
      return true if any_of?(LOOPS, node)
      return false unless node.is_a?(Prism::BeginNode) && node.rescue_clause
      nodes = [node.rescue_clause].compact #: Array[Prism::Node]
      nodes.each { nodes.concat(_1.compact_child_nodes) }
      nodes.any?(Prism::RetryNode)
    end

    # @rbs classes: Array[singleton(Prism::Node)]
    # @rbs node: Prism::Node
    def any_of?(classes, node) = classes.any? { node.is_a?(_1) } #: bool

    # @rbs node: Prism::Node
    def ungroup(node) #: Prism::Node
      while node.is_a?(Prism::ParenthesesNode) && (body = node.body).is_a?(Prism::StatementsNode) && body.body.one?
        node = body.body.fetch(0)
      end
      node
    end

    # The classes that the value of an expression may have, or nil where the
    # checker does not say them all.
    # @rbs node: Prism::Node?
    # @rbs depth: Integer
    def type_of(node, depth) #: Array[String]?
      return ["nil"] if node.nil?
      return if depth > 8
      literal = LITERALS[node.class]
      return [literal] if literal
      case node
      when Prism::ParenthesesNode then type_of(node.body, depth + 1)
      when Prism::StatementsNode then type_of(node.body.last, depth + 1)
      when Prism::ElseNode then type_of(node.statements, depth + 1)
      when Prism::IfNode then join(type_of(node.statements, depth + 1), type_of(node.subsequent, depth + 1))
      when Prism::UnlessNode then join(type_of(node.statements, depth + 1), type_of(node.else_clause, depth + 1))
      when Prism::OrNode then join(type_of(node.left, depth + 1)&.reject { _1 == "nil" }, type_of(node.right, depth + 1))
      when Prism::AndNode then join(type_of(node.left, depth + 1)&.select { %w[nil bool].include?(_1) }, type_of(node.right, depth + 1))
      when Prism::LocalVariableWriteNode then type_of(node.value, depth + 1)
      when Prism::LocalVariableOperatorWriteNode then returned(node, node.binary_operator.to_s)
      when Prism::LocalVariableReadNode
        key = key_of(node) or return
        one, *others = @writes[key]
        type_of(one.value, depth + 1) if one && one.value && others.empty? && !@params.key?(key)
      when Prism::CallNode then returned(node, node.name.to_s)
      when Prism::ArrayNode then holding("::Array", node.elements, depth)
      when Prism::HashNode
        values = node.elements.map { _1.is_a?(Prism::AssocNode) ? _1.value : _1 }
        holding("::Hash", values, depth)
      end
    end

    # The type of a list or a hash written out, by the values in it. The keys
    # of a hash are left out. Empty brackets stand for an empty one.
    # @rbs name: String
    # @rbs values: Array[Prism::Node]
    # @rbs depth: Integer
    def holding(name, values, depth) #: Array[String]
      held = values.flat_map { type_of(_1, depth + 1) || ["untyped"] }
      ["#{name}[#{held.uniq.join(" | ")}]"]
    end

    # @rbs left: Array[String]?
    # @rbs right: Array[String]?
    def join(left, right) = left && right ? left | right : nil #: Array[String]?

    # @rbs node: Prism::Node
    # @rbs name: String
    def returned(node, name) #: Array[String]?
      loc = node.location
      call = (@calls[[loc.start_line, loc.start_character_column]] || []).find do |one|
        finish = one.data["end"]
        one.name == name && (finish.nil? || (finish["line"] == loc.end_line && finish["column"] == loc.end_character_column))
      end
      return unless call && call.kind == "typed"
      found = members(call.data["return_type"].to_s)
      found unless found.empty? || found.any? { !_1.match?(/\A(?:nil|bool|::|\(.* & )/) }
    end

    # The members of a union, as the checker prints one.
    # @rbs text: String
    def members(text) #: Array[String]
      text = text.strip
      return members(text.delete_suffix("?")) | ["nil"] if text.end_with?("?")
      parts = split(text)
      return [PLAIN.fetch(text, text)] if parts.one? && !wrapped?(text)
      return members(text[1...-1].to_s) if parts.one?
      parts.flat_map { members(_1) }.uniq
    end

    # Whether one pair of brackets holds the whole text and no intersection.
    # @rbs text: String
    def wrapped?(text) #: bool
      text.start_with?("(") && text.end_with?(")") && split(text[1...-1].to_s).size > 1
    end

    # @rbs text: String
    # @rbs mark: String
    def split(text, mark = "|") #: Array[String]
      depth = 0
      parts = [+""] #: Array[String]
      text.each_char do |char|
        depth += 1 if "([{".include?(char)
        depth -= 1 if ")]}".include?(char)
        char == mark && depth.zero? ? parts << +"" : parts.last&.concat(char)
      end
      parts.map(&:strip)
    end

    # Whether an object of one type is among those of the other. What a list
    # holds counts only for a call behind it, so the caller says whether.
    # @rbs type: String
    # @rbs held: String
    # @rbs inside: bool
    def covers?(type, held, inside) #: bool
      return true if type == held
      upper, lower = type[/\A::[\w:]+/], held[/\A::[\w:]+/]
      return false unless upper && lower
      return false unless [upper, upper + type[upper.size..].to_s[/\A\[.*\]\z/].to_s].include?(type)
      return false unless upper == lower || (@hierarchy.classes?([upper, lower]) && @hierarchy.under?(lower, upper))
      return true unless inside
      wide, narrow = given_to(type), given_to(held)
      return true if narrow == [""] || (wide.empty? && narrow.empty?)
      # The checker writes a hash with its keys, and a literal here has none.
      wide = wide.last(1) if upper == "::Hash" && narrow.size == 1
      narrow = narrow.last(1) if upper == "::Hash" && wide.size == 1
      upper == lower && wide.size == narrow.size && wide.zip(narrow).all? do |one, other|
        members(other.to_s).all? { |low| members(one).any? { |high| covers?(high, low, true) } }
      end
    end

    # The arguments of a generic type.
    # @rbs type: String
    def given_to(type) #: Array[String]
      text = type[/\A::[\w:]+\[(.*)\]\z/, 1] or return []
      text.empty? ? [""] : split(text, ",")
    end
  end
end
