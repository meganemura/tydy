# frozen_string_literal: true

require_relative "../support/direct_shop"

abort "usage: line_sensitive_local.rb [--emit | --emit-rbs]" unless [[], ["--emit"], ["--emit-rbs"]].include?(ARGV)

signature = <<~RBS
  class Tray
    def origin: () -> Integer
    def use: (Integer) -> Integer
    def value: () -> Integer
  end
RBS
source = <<~'CODE'
  class Tray # 🍵
    def origin = ORIGIN
    def use(value) = value
    def value
      use(
        FORM
      )
    end
  end
CODE

def value(text)
  scope = Module.new
  scope.module_eval(text)
  scope.const_get(:Tray).new.value
end

line_definition = <<~LEAN
  def sourceLine (bytes : List UInt8) (offset : Nat) := 1 + (bytes.take offset).count 10
LEAN
proof = line_definition.dup

def observe(proof, name, original, candidate, accepted, anchor)
  raise "refusal changed the Ruby bytes" unless accepted == original
  first, changed, final = [original, candidate, accepted].map { value(_1) }
  raise "expected an observable line change" unless first != changed && final == first
  proof << <<~LEAN
    def #{name}Original : List UInt8 := #{original.bytes.to_json}
    def #{name}Candidate : List UInt8 := #{candidate.bytes.to_json}
    example : sourceLine #{name}Original #{original.b.index(anchor)} = #{first} := by decide
    example : sourceLine #{name}Candidate #{candidate.b.index(anchor)} = #{changed} := by decide
    example : #{first} ≠ #{changed} := by decide
  LEAN
end

[["__LINE__", "__LINE__ could change", "Selected"], ["origin()", "caller_locations", "Caller"]].each do |expression, reason, name|
  origin = expression == "__LINE__" ? "0" : "caller_locations(1, 1).first&.lineno || 0"
  original = source.sub("ORIGIN", origin).sub("FORM", expression)
  candidate = original.sub("    use(\n      #{expression}", "    saved = #{expression}\n    use(\n      saved")
  accepted, = DirectShop.ticket_edit(
    original, signature, ["extract-local", "lib/ticket.rb:6", expression, "saved"], reason
  )
  observe(proof, name, original, candidate, accepted, expression)
end

original = <<~RUBY_CODE
  class Tray
    def origin = 0
    def use(value) = value
    def value
      saved = 1
      use(saved)
      __LINE__
    end
  end
RUBY_CODE
removed = "    saved = 1\n    use(saved)"
inserted = "    use(1)"
candidate = original.sub(removed, inserted)
accepted, = DirectShop.ticket_edit(original, signature, %w[inline-local lib/ticket.rb:5], "__LINE__ could change")
observe(proof, "Later", original, candidate, accepted, "__LINE__")

method_source = <<~RUBY_CODE
  class Tray
    def use(value) = value
    def value
      use(1)
      method(:marker).source_location&.last || 0
    end
    def marker = 0
  end
RUBY_CODE
method_candidate = method_source.sub("    use(1)", "    saved = 1\n    use(saved)")
method_signature = signature.sub("def origin:", "def marker:")
method_actual, = DirectShop.ticket_edit(
  method_source, method_signature, %w[extract-local lib/ticket.rb:4 1 saved], "source_location in lib/ticket.rb can observe a moved source line"
)
observe(proof, "MethodLocation", method_source, method_candidate, method_actual, "def marker")

constant_source = <<~RUBY_CODE
  class Tray
    def use(value) = value
    def value
      local = 1
      use(local)
      Tray.const_source_location(:MARKER)&.last || 0
    end
    MARKER = 0
  end
RUBY_CODE
constant_candidate = constant_source.sub("    local = 1\n    use(local)", "    use(1)")
constant_signature = signature.sub("def origin: () -> Integer", "MARKER: Integer")
constant_actual, = DirectShop.ticket_edit(
  constant_source, constant_signature, %w[inline-local lib/ticket.rb:4], "const_source_location in lib/ticket.rb can observe a moved source line"
)
observe(proof, "ConstantLocation", constant_source, constant_candidate, constant_actual, "MARKER = 0")

DirectShop.replay(proof, true)
case ARGV
when ["--emit-rbs"]
  start = original.b.index(removed)
  leading = original.byteslice(0, start)
  suffix = original.byteslice((start + removed.bytesize)..)
  offset = suffix.b.index("__LINE__")
  puts <<~LEAN
    import Rbs.EditTransport
    open Rbs.EditTransport

    #{proof.delete_prefix(line_definition)}
    def laterEdit : Replacement :=
      ⟨#{leading.bytes.to_json}, #{removed.bytes.to_json}, #{inserted.bytes.to_json}, #{suffix.bytes.to_json}⟩
    example : before laterEdit = LaterOriginal ∧ after laterEdit = LaterCandidate := by decide
    example : transport laterEdit #{original.b.index("__LINE__")} #{"__LINE__".bytesize} = some #{candidate.b.index("__LINE__")} := by decide
    example : sourceLine (after laterEdit) (laterEdit.keptBefore.length + laterEdit.inserted.length + #{offset}) ≠
        sourceLine (before laterEdit) (laterEdit.keptBefore.length + laterEdit.removed.length + #{offset}) := by
      intro same
      have unbalanced : newlineCount laterEdit.inserted ≠ newlineCount laterEdit.removed := by decide
      exact unbalanced ((sourceLine_suffix_iff laterEdit #{offset}).mp same)
  LEAN
when ["--emit"]
  puts proof
else
  puts "Reproduced five changed CRuby line observations. Lean checked the source bytes and the editor refused all five writes."
end
