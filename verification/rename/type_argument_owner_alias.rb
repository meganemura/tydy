# frozen_string_literal: true

require_relative "type_applications"

source = <<~RUBY_CODE
  module Lib
  end
  Names = Lib
  module Outer
    class Names::Kept
      def pick = nil
      def value
        pick() # $ tea
      end
    end
  end
RUBY_CODE
signature = <<~RBS
  type tea = Integer
  module Lib
    class Kept
      type tea = Symbol
      def pick: [T] () -> nil
      def value: () -> nil
    end
  end
  module Names = Lib
  module Outer
    type tea = Float
  end
RBS

proof = Dir.mktmpdir("tydy-type-argument-owner") do |dir|
  %w[lib sig].each { Dir.mkdir(File.join(dir, _1)) }
  ruby = File.join(dir, "lib/items.rb")
  rbs = File.join(dir, "sig/items.rbs")
  File.write(ruby, source)
  File.write(rbs, signature)
  File.write(File.join(dir, "Steepfile"), "target :lib do\n  signature 'sig'\n  check 'lib'\nend\n")
  original = TypeApplications.observe(dir)
  out = StringIO.new
  status = Tydy::CLI.new(out, $stderr).run(%W[inline-type Lib::Kept::tea --root #{dir} --write])
  raise out.string unless status.zero? && JSON.parse(out.string.lines.last).dig("result", "verdict") == "written"
  result = File.read(ruby)
  raise "unexpected edit" unless result == source.sub("# $ tea", "# $ ::Symbol")
  [source, result].each do |text|
    scope = Module.new
    scope.module_eval(text)
    raise "different Ruby result" unless scope::Lib::Kept.new.value.nil?
  end
  actual = TypeApplications.observe(dir)
  File.write(ruby, source)
  stale = TypeApplications.observe(dir)

  <<~LEAN
    import TypeArguments
    open TypeArguments
    def original : List Arg := [⟨[], #{original.fetch(0).to_json}⟩]
    def actual : List Arg := [⟨[], #{actual.fetch(0).to_json}⟩]
    def stale : List Arg := [⟨[], #{stale.fetch(0).to_json}⟩]
    def beforeName (name : String) := if name = "::Lib::Kept::tea" then "::Symbol" else name

    example : original = [⟨[], "::Lib::Kept::tea"⟩] ∧ actual = [⟨[], "::Symbol"⟩] := by decide
    example : original.length = actual.length ∧
        ∀ i : Nat, original[i]?.map (read beforeName) = actual[i]?.map (read id) :=
      preserves "::Lib::Kept::tea" "::Symbol" original actual beforeName id
        (by decide) (by intro n h; simp [beforeName, h]) (by decide)
    example : check "::Lib::Kept::tea" "::Symbol" original stale = false := by decide
  LEAN
end
DirectShop.replay(proof, true)
puts "Preserved the explicit argument through the module alias and detected the stale spelling."
