# frozen_string_literal: true

require_relative "direct_shop"

abort "usage: line_sensitive_local.rb [--emit]" unless [[], ["--emit"]].include?(ARGV)

signature = <<~RBS
  class Tray
    def origin: () -> Integer
    def use: (Integer) -> Integer
    def value: () -> Integer
  end
RBS
source = <<~'CODE'
  class Tray # 🍵
    def origin = caller_locations(1, 1).first&.lineno || 0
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

proof = +<<~LEAN
  def sourceLine (bytes : List UInt8) (offset : Nat) := 1 + (bytes.take offset).count 10
LEAN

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
  original = source.sub("FORM", expression)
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
candidate = original.sub("    saved = 1\n    use(saved)", "    use(1)")
accepted, = DirectShop.ticket_edit(original, signature, %w[inline-local lib/ticket.rb:5], "__LINE__ could change")
observe(proof, "Later", original, candidate, accepted, "__LINE__")

DirectShop.replay(proof, true)
puts ARGV.empty? ? "Reproduced three changed CRuby line observations. Lean checked the source bytes and the editor refused all three writes." : proof
