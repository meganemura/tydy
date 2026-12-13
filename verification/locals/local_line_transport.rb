# frozen_string_literal: true

require_relative "../support/direct_shop"

module LocalLineTransport
  module_function

  SOURCE = <<~'RUBY'
    # frozen_string_literal: true
    class Tray # 🍵
      def value
        early = __LINE__
        saved = "tea
    "
        LAYOUT
      end
    end
  RUBY

  CASES = {
    balanced: ["[saved, saved, early, __LINE__, __LINE__]", "[String, String, Integer, Integer, Integer]"],
    intervening: ["[saved, __LINE__, saved, early, __LINE__]", "[String, Integer, String, Integer, Integer]"]
  }.freeze

  def matching_nodes(text)
    root = Prism.parse(text).value
    nodes = [root]
    result = []
    until nodes.empty?
      node = nodes.pop
      result << node if yield(node)
      nodes.concat(node.compact_child_nodes)
    end
    result.sort_by { _1.location.start_offset }
  end

  def source_lines(text)
    matching_nodes(text) { _1.is_a?(Prism::SourceLineNode) }.map(&:location)
  end

  def replacement(text, span, inserted)
    { kept_before: text.byteslice(0...span.begin), removed: text.byteslice(span),
      inserted:, suffix: text.byteslice(span.end..) }
  end

  def written(step)
    step.values_at(:kept_before, :inserted, :suffix).join
  end

  def observations(text)
    scope = Module.new
    scope.module_eval(text)
    values = scope.const_get(:Tray).new.value
    left, right = values.grep(String)
    raise "changed string identity" unless left.equal?(right) && left.frozen?
    values
  end

  def experiment(name, layout, type)
    source = SOURCE.sub("LAYOUT", layout)
    signature = "class Tray\n  def value: () -> #{type}\nend\n"
    refusal = "__LINE__ could change" if name == :intervening
    actual, actual_signature = DirectShop.ticket_edit(source, signature, %w[inline-local lib/ticket.rb:5], refusal)
    raise "unexpected signature change" unless actual_signature == signature
    assignment = matching_nodes(source) { _1.is_a?(Prism::LocalVariableWriteNode) && _1.name == :saved }.fetch(0)
    reads = matching_nodes(source) { _1.is_a?(Prism::LocalVariableReadNode) && _1.name == :saved }.map(&:location)
    raise "expected two reads" unless reads.size == 2
    start = source.byteslice(0...assignment.location.start_offset).b.rindex("\n") + 1
    stop = source.b.index("\n", assignment.location.end_offset) + 1
    literal = assignment.value.slice
    current = source
    phases = [source_lines(source)]
    steps = reads.reverse.map do |read|
      step = replacement(current, read.start_offset...read.end_offset, literal)
      current = written(step)
      phases << source_lines(current)
      step
    end
    steps << replacement(current, start...stop, "")
    candidate = written(steps.last)
    phases << source_lines(candidate)

    raise "unexpected rewrite" unless actual == (refusal ? source : candidate)
    raise "different total line count" unless source.count("\n") == candidate.count("\n")
    before = observations(source)
    after = observations(candidate)
    expected = if refusal
      [["tea\n", 7, "tea\n", 4, 7], ["tea\n", 6, "tea\n", 4, 7]]
    else
      [["tea\n", "tea\n", 4, 7, 7]] * 2
    end
    raise [before, after].inspect unless [before, after] == expected
    [steps, phases]
  end

  def step_term(step)
    fields = step.values_at(:kept_before, :removed, :inserted, :suffix).map { "bytes #{_1.to_json}" }
    "⟨#{fields.join(', ')}⟩"
  end

  def lean(name, steps, locations_by_phase)
    lines = ["namespace #{name.capitalize}"]
    steps.each_with_index do |step, i|
      lines << "def step#{i} : Replacement := #{step_term(step)}"
      if i.positive?
        lines << "private theorem join#{i} : after step#{i - 1} = before step#{i} := by decide"
      end
    end
    locations_by_phase.first.zip(locations_by_phase.last).each_with_index do |(start, finish), j|
      difference = start.start_line - finish.start_line
      raise "unexpected line increase" if difference.negative?
      lines << "theorem line#{j} : sourceLine (after step2) #{finish.start_offset} + #{difference} ="
      lines << "    sourceLine (before step0) #{start.start_offset} := by"
      steps.each_with_index do |step, i|
        before = locations_by_phase.fetch(i).fetch(j)
        after = locations_by_phase.fetch(i + 1).fetch(j)
        stays_in_prefix = before.end_offset <= step.fetch(:kept_before).bytesize
        removed = stays_in_prefix ? 0 : step.fetch(:removed).count("\n")
        inserted = stays_in_prefix ? 0 : step.fetch(:inserted).count("\n")
        lines << "  have delta#{i} := sourceLine_transport_delta step#{i} #{before.start_offset} #{before.length} #{after.start_offset} (by decide)"
        lines << "  change sourceLine (after step#{i}) #{after.start_offset} + #{removed} ="
        lines << "    sourceLine (before step#{i}) #{before.start_offset} + #{inserted} at delta#{i}"
        lines << "  rw [join#{i + 1}] at delta#{i}" if i + 1 < steps.size
      end
      lines << "  omega"
    end
    (lines << "end #{name.capitalize}").join("\n")
  end
end

abort "usage: local_line_transport.rb [--emit-lean]" unless [[], ["--emit-lean"]].include?(ARGV)
results = LocalLineTransport::CASES.map do |name, (layout, type)|
  [name, *LocalLineTransport.experiment(name, layout, type)]
end
if ARGV.empty?
  puts "Allowed the balanced inlining and refused the edit that changed an intervening source line."
else
  puts <<~LEAN
    import Rbs.EditTransport
    open Rbs.EditTransport
    set_option maxRecDepth 10000
    def bytes (text : String) : List UInt8 := text.toUTF8.data.toList
  LEAN
  results.each { |name, steps, locations| puts LocalLineTransport.lean(name, steps, locations) }
end
