# frozen_string_literal: true

require_relative "../support/direct_shop"

module MethodLocationTransport
  module_function

  SOURCE = <<~'RUBY'
    class Parent
      def marker = 0
    end
    class Tray < Parent # 🍵
      def use(value) = value
      def value
        use(1)
      end
      OVERRIDE
      def position
        selected = method(:marker)
        [selected.owner, selected.original_name, method(:marker).source_location&.last || 0]
      end
    end
  RUBY

  SIGNATURE = <<~RBS
    class Parent
      def marker: () -> Integer
    end
    class Tray < Parent
      def use: (Integer) -> Integer
      def value: () -> Integer
      def position: () -> [Module, Symbol, Integer]
    end
  RBS

  def declarations(text, name = :marker)
    parsed = Prism.parse(text)
    raise parsed.errors.inspect unless parsed.success?
    parsed.value.statements.body.grep(Prism::ClassNode).to_h do |definition|
      methods = definition.body.body.select do |node|
        node.is_a?(Prism::DefNode) && node.receiver.nil? && node.name == name
      end
      raise "ambiguous declaration" if methods.size > 1
      at = methods.first&.location
      raise "missing def token" if at && text.byteslice(at.start_offset, 3) != "def"
      [definition.constant_path.slice, at]
    end.compact
  end

  def observe(text)
    scope = Module.new
    scope.module_eval(text)
    tray = scope.const_get(:Tray).new
    owner, original_name, line = tray.position
    name = %w[Parent Tray].find { scope.const_get(_1).equal?(owner) }
    raise "unexpected observed owner" unless name
    raise "CRuby and Prism disagree on the declaration line" unless declarations(text, original_name).fetch(name).start_line == line
    [tray.value, name, original_name, line]
  end

  def replacement(text, span, content)
    { kept_before: text.byteslice(0...span.begin), removed: text.byteslice(span),
      inserted: content, suffix: text.byteslice(span.end..) }
  end

  def written(step)
    step.values_at(:kept_before, :inserted, :suffix).join
  end

  def experiment(name, definition, expected)
    original = SOURCE.sub("OVERRIDE", definition)
    signature = definition.empty? ? SIGNATURE : SIGNATURE.sub("  def position:", "  def marker: () -> Integer\n  def position:")
    if name == "aliased"
      signature = signature.sub("  def marker: () -> Integer\n  def position:", "  def redirected: () -> Integer\n  alias marker redirected\n  def position:")
    end
    call = Prism.parse(original).value.breadth_first_search { _1.is_a?(Prism::CallNode) && _1.name == :use }
    value = call.arguments.arguments.fetch(0)
    raise "unexpected selected argument" unless value.is_a?(Prism::IntegerNode) && value.value == 1
    argument = value.location
    first = replacement(original, argument.start_offset...argument.end_offset, "saved")
    intermediate = written(first)
    insertion = original.byteslice(0...call.location.start_offset).b.rindex("\n") + 1
    second = replacement(intermediate, insertion...insertion, "    saved = #{value.slice}\n")
    candidate = written(second)
    refusal = "source_location" unless name == "inherited"
    line = value.location.start_line
    actual, actual_signature = DirectShop.ticket_edit(
      original, signature, ["extract-local", "lib/ticket.rb:#{line}", value.slice, "saved"], refusal
    )
    expected_source = refusal ? original : candidate
    raise "unexpected file bytes" unless actual == expected_source && actual_signature == signature

    before = observe(original)
    after = observe(candidate)
    raise [before, after].inspect unless [before, after] == expected
    body = before[2]
    raise "changed observed body" unless after[2] == body
    named_owners = declarations(original).keys.sort
    raise "expected only the inherited marker declaration" if name == "aliased" && named_owners != ["Parent"]
    {
      name:, steps: [first, second], observations: [before, after], named_owners:,
      declarations: [original, intermediate, candidate].map do |text|
        declarations(text).merge(declarations(text, body))
      end
    }
  end

  def step_term(step)
    fields = step.values_at(:kept_before, :removed, :inserted, :suffix).map { "bytes #{_1.to_json}" }
    "⟨#{fields.join(', ')}⟩"
  end

  def line_proof(owner, record)
    before, middle, after = record.fetch(:declarations).map { _1.fetch(owner).start_offset }
    <<~LEAN
      def #{owner}Before : Nat := #{before}
      def #{owner}Middle : Nat := #{middle}
      def #{owner}After : Nat := #{after}
      example : transport replaceArgument #{owner}Before 3 = some #{owner}Middle := by decide
      example : transport insertLocal #{owner}Middle 3 = some #{owner}After := by decide
      example : slice (before replaceArgument) #{owner}Before 3 = bytes "def" := by decide
      example : slice (after insertLocal) #{owner}After 3 = bytes "def" := by decide
    LEAN
  end

  def delta_proof(owner, record)
    before, after = record.fetch(:observations)
    delta = after[3] - before[3]
    raise "unexpected earlier declaration line" if delta.negative?
    steps = record.fetch(:steps)
    definitions = record.fetch(:declarations)
    changes = steps.each_with_index.map do |step, i|
      prefix = definitions.fetch(i).fetch(owner).start_offset + 3 <= step.fetch(:kept_before).bytesize
      prefix ? [0, 0] : step.values_at(:removed, :inserted).map { _1.count("\n") }
    end
    <<~LEAN
      theorem observedDelta :
          sourceLine (after insertLocal) #{owner}After = sourceLine (before replaceArgument) #{owner}Before + #{delta} := by
        have first := sourceLine_transport_delta replaceArgument #{owner}Before 3 #{owner}Middle (by decide)
        change sourceLine (after replaceArgument) #{owner}Middle + #{changes[0][0]} =
          sourceLine (before replaceArgument) #{owner}Before + #{changes[0][1]} at first
        have connected : after replaceArgument = before insertLocal := by decide
        rw [connected] at first
        have second := sourceLine_transport_delta insertLocal #{owner}Middle 3 #{owner}After (by decide)
        change sourceLine (after insertLocal) #{owner}After + #{changes[1][0]} =
          sourceLine (before insertLocal) #{owner}Middle + #{changes[1][1]} at second
        omega
    LEAN
  end

  def lean(record)
    before, after = record.fetch(:observations)
    remove, insert = record.fetch(:steps)
    owner = before[1]
    proof = <<~LEAN
      namespace #{record.fetch(:name).capitalize}

      def replaceArgument : Replacement := #{step_term(remove)}
      def insertLocal : Replacement := #{step_term(insert)}

      example : after replaceArgument = before insertLocal := by decide
      #{line_proof("Parent", record)}
      example : sourceLine (before replaceArgument) ParentBefore = sourceLine (after insertLocal) ParentAfter := by decide
    LEAN
    if owner == "Tray"
      proof << line_proof("Tray", record)
      proof << <<~LEAN
        example : transport insertLocal TrayMiddle 3 ≠ some ParentAfter := by decide
        example : sourceLine (before replaceArgument) TrayBefore ≠ sourceLine (after insertLocal) TrayAfter := by decide
      LEAN
    end
    if record.fetch(:name) == "aliased"
      proof << <<~LEAN
        def ownersOfNamedDef : List String := #{record.fetch(:named_owners).to_json}
        example : ownersOfNamedDef = ["Parent"] := by decide
        example : #{before[2].to_s.to_json} ≠ "marker" := by decide
      LEAN
    end
    proof << <<~LEAN
      #{delta_proof(owner, record)}
      def observedOwnerBefore : String := #{before[1].to_json}
      def observedOwnerAfter : String := #{after[1].to_json}
      example : observedOwnerBefore = observedOwnerAfter := by decide
      example : sourceLine (before replaceArgument) #{owner}Before = #{before[3]} := by decide
      example : sourceLine (after insertLocal) #{owner}After = #{after[3]} := by decide

      end #{record.fetch(:name).capitalize}
    LEAN
  end
end

abort "usage: method_location_transport.rb [--emit-lean]" unless [[], ["--emit-lean"]].include?(ARGV)
records = [
  MethodLocationTransport.experiment("inherited", "", [[1, "Parent", :marker, 2], [1, "Parent", :marker, 2]]),
  MethodLocationTransport.experiment("overridden", "def marker = 1", [[1, "Tray", :marker, 9], [1, "Tray", :marker, 10]]),
  MethodLocationTransport.experiment("aliased", "def redirected = 1\n  alias marker redirected",
                                     [[1, "Tray", :redirected, 9], [1, "Tray", :redirected, 10]])
]
if ARGV.empty?
  puts "Preserved an inherited method location and refused the shifted override and alias."
else
  puts <<~LEAN
    import Rbs.EditTransport
    open Rbs.EditTransport
    set_option maxRecDepth 8000
    def bytes (text : String) : List UInt8 := text.toUTF8.data.toList
  LEAN
  records.each { puts MethodLocationTransport.lean(_1) }
end
