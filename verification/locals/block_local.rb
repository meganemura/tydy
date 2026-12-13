# frozen_string_literal: true

# Measure the binding depths of the actual proposal, including refused
# cases. Run only the fixed snippets constructed in this file.
require_relative "../support/direct_shop"

module BlockLocal
  module_function

  SIG = "class Ticket\n  def run: (Array[Hash[Symbol, Symbol]?] rows) -> Symbol\nend\n"
  CALL = "entry&.fetch(:after)"
  EACH = "rows.each do |entry|\n      #{CALL}\n    end"
  LAMBDA = "callback = ->(entry) do\n      #{CALL}\n    end\n    callback.call(rows.first)"

  def depths(code)
    tree = Prism.parse(code)
    abort "unsupported proposal" unless tree.success?
    writes = tree.value.breadth_first_search_all do |node|
      node.is_a?(Prism::LocalVariableWriteNode) && node.value.slice == ":after"
    end
    calls = tree.value.breadth_first_search_all { _1.is_a?(Prism::CallNode) && _1.name == :fetch }
    abort "unexpected binding count" unless writes.one? && calls.one?
    read = calls.first.arguments.arguments.fetch(0)
    abort "unexpected replacement" unless read.is_a?(Prism::LocalVariableReadNode) && read.name == writes.first.name
    [writes.first.depth, read.depth]
  end

  def observe(code, rows)
    mod = Module.new
    mod.module_eval(code)
    mod::Ticket.new.run(rows)
  end

  def verify(body, depth, name = "chosen")
    source = "class Ticket\n  def run(rows)\n    #{body}\n  end\nend\n"
    line = source.lines.index { _1.include?(CALL) } + 1
    indent = source.lines.fetch(line - 1)[/\A */]
    proposed = source.sub(CALL, "#{name} = :after\n#{indent}entry&.fetch(#{name})")
    args = ["extract-local", "lib/ticket.rb:#{line}", ":after", name]
    actual, sig = DirectShop.ticket_edit(source, SIG, args, depth.zero? ? nil : "capture a local")
    abort "unexpected edit" unless sig == SIG && actual == (depth.zero? ? proposed : source)
    write, read = depths(proposed)
    abort "unexpected lexical depth" unless [write, read] == [depth, depth]
    [[nil], [{ after: :paid }]].each do |rows|
      before = observe(source, rows)
      after = observe(proposed, rows)
      if depth.zero?
        abort "fresh local changed output" unless before == after
      else
        abort "counterexample lost" unless [before, after] == [:before, :after]
      end
    end
    binding = "⟨#{write}, #{read}⟩"
    if depth.zero?
      "example : Valid #{binding} := (check_iff _).mp (by decide)\n"
    else
      <<~LEAN
        example : ¬ Valid #{binding} := by rw [← check_iff]; decide
        example : store #{binding} (fun _ => false) true #{depth} ≠ false :=
          (changed #{binding} (fun _ => false) true #{depth - 1}).mpr (by decide)
      LEAN
    end
  end

  def proof
    proof = +"import BlockLocal\nopen BlockLocal\n"
    proof << verify("chosen = :before\n    #{EACH}\n    chosen", 1)
    proof << verify("chosen = :before\n    #{LAMBDA}\n    chosen", 1)
    proof << verify("chosen = :before\n    1.times do\n      #{EACH}\n    end\n    chosen", 2)
    proof << verify("chosen = :outer\n    result = :other\n    1.times do |; chosen|\n      chosen = :before\n      #{EACH}\n      result = chosen\n    end\n    result", 1)
    proof << verify("#{EACH}\n    chosen = :later\n    chosen", 0)
    proof << verify("chosen = :before\n    #{EACH}\n    chosen", 0, "saved")
    proof << verify("#{LAMBDA} || :skipped", 0, "saved")
    # Depth zero alone cannot authorize reuse of an explicitly declared
    # block local. The existing freshness check handles this case first.
    shadow = EACH.sub("|entry|", "|entry; chosen|")
    existing = "class Ticket\n  def run(rows)\n    chosen = :outer\n    #{shadow}\n    chosen\n  end\nend\n"
    DirectShop.ticket_edit(existing, SIG, ["extract-local", "lib/ticket.rb:5", ":after", "chosen"], "already a local")
    proof << "example : check ⟨0, 1⟩ = false := by decide\n"
    proof
  end
end

abort "usage: block_local.rb [--emit]" unless [[], ["--emit"]].include?(ARGV)
proof = BlockLocal.proof
DirectShop.replay(proof, true)
puts ARGV.empty? ? "Refused four captures and an occupied name. Preserved three fresh bindings. Compared fourteen CRuby pairs." : proof
