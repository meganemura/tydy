# frozen_string_literal: true

require_relative "type_applications"

proof = Dir.mktmpdir("tydy-type-argument-context") do |tmp|
  dir = Pathname(tmp)
  %w[lib sig].each { dir.join(_1).mkdir }
  dir.join("Steepfile").write("target :lib do\n  signature 'sig'\n  check 'lib'\nend\n")
  source = <<~RUBY
    module Lib
      class Kept
        def pick = nil
        def value; pick(); end; end; end # $ tea
  RUBY
  signature = <<~RBS
    type tea = Integer
    module Lib
      type tea = String
      type menu = tea
      class Kept
        def pick: [A] () -> nil
        def value: () -> nil
      end
    end
  RBS
  ruby = dir.join("lib/items.rb")
  ruby.write(source)
  dir.join("sig/items.rbs").write(signature)
  before = TypeApplications.observe(dir)
  out = StringIO.new
  code = Tydy::CLI.new(out, $stderr).run(%W[inline-type Lib::tea --root #{tmp} --checker steep --write])
  raise out.string unless code.zero? && JSON.parse(out.string.lines.last).dig("result", "verdict") == "written"
  actual = TypeApplications.observe(dir)
  ruby.write(source)
  stale = TypeApplications.observe(dir)
  raise [before, actual, stale].inspect unless [before, actual, stale] == [["::Lib::tea"], ["::String"], ["::tea"]]

  <<~LEAN
    import TypeArguments
    open TypeArguments
    def original : List Arg := [⟨[], #{before.first.to_json}⟩]
    def actual : List Arg := [⟨[], #{actual.first.to_json}⟩]
    def stale : List Arg := [⟨[], #{stale.first.to_json}⟩]
    def beforeName (n : String) := if n = "::Lib::tea" then "::String" else n

    example : original.length = actual.length ∧
        ∀ i : Nat, original[i]?.map (read beforeName) = actual[i]?.map (read id) :=
      preserves "::Lib::tea" "::String" original actual beforeName id
        (by decide) (by intro n h; simp [beforeName, h]) (by decide)

    example : check "::Lib::tea" "::String" original stale = false := by decide
  LEAN
end
DirectShop.replay(proof, true)
puts "Preserved the call's explicit argument when its comment follows the closing end."
