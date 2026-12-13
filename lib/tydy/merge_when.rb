# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # Join two adjacent tests in a finite symbol case. The second body
  # survives only if its calls still agree with both original bodies.
  class MergeWhen
    # @rbs @source: Source
    # @rbs @before: Calls
    # @rbs @path: String
    # @rbs @line: Integer
    # @rbs @case_line: Integer
    # @rbs @index: Integer
    # @rbs @first: Prism::StatementsNode?
    # @rbs @second_line: Integer
    # @rbs @delta: Integer
    # @rbs @tests: Array[Symbol]
    # @rbs @body: Array[String]

    attr_reader :edits #: Array[Rename::Edit]
    attr_reader :blockers #: Array[Rename::Blocker]
    attr_reader :missing #: Array[Symbol]

    # @rbs calls: Calls
    # @rbs source: Source
    # @rbs steep: SteepCalls
    # @rbs at: String
    def initialize(calls, source, steep, at:) #: void
      match = at.match(/\A(.+):(\d+)\z/) or raise ArgumentError, "the place is FILE:LINE"
      @path = match[1].to_s
      @line = match[2].to_i
      @source = source
      @before = calls
      @edits = []
      @blockers = []
      @tests = []
      @body = []
      @missing = []
      @case_line = @index = @second_line = @delta = 0
      plan(steep)
    end

    def ok? #: bool
      blockers.empty?
    end

    def write #: Hash[String, String]
      edit = edits.fetch(0)
      text = @source.text(@path)
      out = text.dup
      out[edit.from...edit.to] = edit.text.b
      File.binwrite(File.join(@source.root, @path), out)
      { @path => text }
    end

    # The second test moves to the first line. Discard only calls inside
    # the first body, never its === or a diagnostic on the same line.
    # @rbs after: Calls
    # @rbs steep: SteepCalls
    def differences(after, steep) #: Array[[String, Integer, Integer]]
      first = @first or raise Error, "no branches to merge"
      files = @before.files.map do |file|
        if file["path"] == @path
          records = file["calls"] #: Array[Hash[String, untyped]]
          kept = records.reject do |call|
            offset = @source.offset(@path, call.dig("start", "line"), call.dig("start", "column"))
            first.location.start_offset <= offset && offset < first.location.end_offset
          end
          file.merge("calls" => kept)
        else
          file
        end
      end
      changes = Calls.new({ "files" => files }).differences(after, [[@path, @second_line, @delta]])
      source = Source.new(@source.root, after.ruby_paths)
      node = cases(source, after).find { _1.location.start_line == @case_line }
      predicate = node&.predicate
      values = steep.symbols_at(@path, predicate.location) if predicate
      unless node && values && tests(source, after, node) == @tests && (values - @tests).sort == missing && (@tests - values).empty?
        changes << ["the symbol tests or the missing values changed", 1, 0]
      end
      body = node&.conditions&.[](@index)&.statements
      unless body && body_calls(source, after, body) == @body
        changes << ["the merged body no longer makes the same calls", 1, 0]
      end
      changes
    end

    private

    # @rbs reason: String
    # @rbs fix: String
    def refuse(reason, fix) #: nil
      blockers << Rename::Blocker.new(path: @path, line: @line, reason: reason, fix: fix)
      nil
    end

    # @rbs source: Source
    # @rbs calls: Calls
    def cases(source, calls) #: Array[Prism::CaseNode]
      nodes = [] #: Array[Prism::CaseNode]
      return nodes unless calls.ruby_paths.include?(@path) && source.ruby_paths.include?(@path) && source.tree(@path).success?
      source.each_visit(@path) { |v| nodes << v.node if v.node.is_a?(Prism::CaseNode) }
      nodes
    end

    # @rbs steep: SteepCalls
    def plan(steep) #: void
      pairs = [] #: Array[[Prism::CaseNode, Integer]]
      cases(@source, @before).each do |node|
        node.conditions.each_with_index do |branch, index|
          next if index + 1 == node.conditions.size
          following = node.conditions.fetch(index + 1)
          if branch.location.start_line == @line ||
             (node.location.start_line == @line && branch.statements && branch.statements.slice == following.statements&.slice)
            pairs << [node, index]
          end
        end
      end
      unless pairs.size == 1
        return refuse("expected one pair of adjacent when branches", "select the line of the first when in a case Steep checks")
      end
      node, @index = pairs.fetch(0)
      @case_line = node.location.start_line
      predicate = node.predicate
      unless predicate && (values = steep.symbols_at(@path, predicate.location))
        return refuse("the subject has no finite set of symbols", "give it a literal union such as :paid | :void")
      end
      symbols = tests(@source, @before, node)
      unless symbols && symbols.uniq == symbols && (symbols - values).empty?
        return refuse("the tests are not distinct, typed symbol literals in the subject's type", "use each possible symbol at most once")
      end
      @tests = symbols
      @missing = (values - symbols).sort
      join(node.conditions.fetch(@index), node.conditions.fetch(@index + 1))
    end

    # Check the location of every test in order, even when several
    # Symbol#=== calls now share one line and one receiver type.
    # @rbs source: Source
    # @rbs calls: Calls
    # @rbs node: Prism::CaseNode
    def tests(source, calls, node) #: Array[Symbol]?
      checks = calls.named("===").select { _1.path == @path && _1.kind == "typed" && _1.decls == ["::Symbol#==="] }
      node.conditions.flat_map(&:conditions).map do |test|
        return unless test.is_a?(Prism::SymbolNode) && test.location.start_line == test.location.end_line
        return unless checks.one? { source.offset(@path, _1.line, _1.column) == test.location.start_offset }
        test.unescaped.to_sym
      end
    end

    # @rbs a: Prism::WhenNode
    # @rbs b: Prism::WhenNode
    def join(a, b) #: void
      first = a.statements
      second = b.statements
      unless a.conditions.size == 1 && b.conditions.size == 1 && first && second && first.slice == second.slice && first === second
        return refuse("the branches do not have one test each and identical bodies", "choose adjacent single-symbol branches with the same statements")
      end
      unless plain?(first) && separate?(a, b)
        return refuse("the branches bind names, transfer control, depend on line numbers or share lines with comments or code", "use plain expressions on separate, uncommented branches")
      end
      calls = body_calls(@source, @before, first)
      unless calls && calls == body_calls(@source, @before, second)
        return refuse("the bodies do not make the same typed calls", "keep branches that depend on different narrowed types separate")
      end
      @first = first
      @body = calls
      left = a.conditions.fetch(0)
      right = b.conditions.fetch(0)
      @second_line = right.location.start_line
      @delta = left.location.start_line - @second_line
      edits << Rename::Edit.new(path: @path, from: left.location.end_offset, to: right.location.end_offset, text: ", #{right.slice}", why: "when")
    end

    # @rbs a: Prism::WhenNode
    # @rbs b: Prism::WhenNode
    def separate?(a, b) #: bool
      return false unless a.location.start_line < b.location.start_line
      return false unless [a, b].all? { _1.location.start_line == _1.conditions.fetch(0).location.start_line }
      lines = @source.text(@path).lines
      return false unless lines.fetch(a.location.start_line - 1).match?(/\A[ \t]*when\b/)
      return false unless lines.fetch(b.location.start_line - 1).match?(/\A[ \t]*when\b/)
      return false unless lines.fetch(b.location.end_line - 1).byteslice(b.location.end_column..).to_s.strip.empty?
      return false if @source.tree(@path).comments.any? { _1.location.start_line.between?(a.location.start_line, b.location.end_line) }
      # Deleting a line also changes __LINE__ in later, unrelated code.
      @source.each_visit(@path) do |visit|
        return false if visit.node.is_a?(Prism::SourceLineNode) && visit.node.location.start_line >= a.location.start_line
      end
      true
    end

    # @rbs node: Prism::Node
    def plain?(node) #: bool
      case node
      when Prism::StatementsNode, Prism::ArgumentsNode, Prism::ArrayNode
        node.compact_child_nodes.all? { plain?(_1) }
      when Prism::CallNode
        !%i[binding eval throw raise fail].include?(node.name) && node.compact_child_nodes.all? { plain?(_1) }
      when Prism::StringNode
        !node.opening_loc&.slice&.start_with?("<<")
      when Prism::SymbolNode, Prism::TrueNode, Prism::FalseNode, Prism::NilNode, Prism::IntegerNode, Prism::FloatNode,
           Prism::SelfNode, Prism::InstanceVariableReadNode, Prism::LocalVariableReadNode, Prism::ConstantReadNode
        true
      else
        false
      end
    end

    # A tally alone could miss calls exchanging declarations. Match by
    # offset inside the identical source, including calls on the same line.
    # @rbs source: Source
    # @rbs calls: Calls
    # @rbs body: Prism::StatementsNode
    def body_calls(source, calls, body) #: Array[String]?
      rows = [] #: Array[String]
      expected = [] #: Array[Integer]
      source.each_visit(@path) do |visit|
        node = visit.node
        next unless node.is_a?(Prism::CallNode)
        at = node.location.start_offset
        expected << at if body.location.start_offset <= at && at < body.location.end_offset
      end
      positions = [] #: Array[Integer]
      calls.each_call.each do |call|
        next unless call.path == @path
        at = source.offset(@path, call.line, call.column)
        next unless body.location.start_offset <= at && at < body.location.end_offset
        return unless call.kind == "typed" && call.decls.any? && call.data["return_type"] != "untyped"
        positions << at
        rows << [at - body.location.start_offset, call.name, call.receiver_type, call.data["return_type"], call.decls.sort].to_s
      end
      rows if positions.sort == expected.sort
    end
  end
end
