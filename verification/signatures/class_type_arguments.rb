# frozen_string_literal: true

require_relative "type_applications"

def class_arguments(dir)
  TypeApplications.observe(dir).map do |text|
    type = RBS::Parser.parse_type(text, require_eof: true)
    wrappers = []
    while type.is_a?(RBS::Types::ClassInstance) && type.name.to_s == "::Array" && type.args.one?
      wrappers << ".array"
      type = type.args.first
    end
    raise text unless type.is_a?(RBS::Types::ClassInstance) && type.args.empty?
    "⟨[#{wrappers.join(", ")}], #{type.name.to_s.to_json}⟩"
  end.then { "[#{_1.join(", ")}]" }
end

proof = Dir.mktmpdir("tydy-class-arguments") do |tmp|
  dir = Pathname(tmp)
  %w[lib sig].each { dir.join(_1).mkdir }
  dir.join("Steepfile").write("target :lib do\n  signature 'sig'\n  check 'lib'\nend\n")
  source = <<~RUBY
    class Old
    end
    module Lib
      class Old
      end
      class Kept
        def pick(_label) = nil
        def value
          pick("🍵") # $ Array[Old], ::Old
        end
      end
    end
  RUBY
  signature = <<~RBS
    class Old
    end
    module Lib
      class Old
      end
      class Kept
        def pick: [A, B] (String) -> nil
        def value: () -> nil
      end
    end
  RBS
  ruby = dir.join("lib/items.rb")
  sig = dir.join("sig/items.rbs")
  ruby.write(source)
  sig.write(signature)
  before = class_arguments(dir)
  out = StringIO.new
  code = Tydy::CLI.new(out, $stderr).run(%W[class Lib::Old New --root #{tmp} --checker steep --write])
  raise out.string unless code.zero? && JSON.parse(out.string.lines.last).dig("result", "verdict") == "written"
  actual = class_arguments(dir)
  ruby.write(source.sub("  class Old", "  class New"))
  missed = class_arguments(dir)

  ruby.write(source)
  sig.write(signature)
  out = StringIO.new
  code = Tydy::CLI.new(out, $stderr).run(%W[delete-class Lib::Old --root #{tmp} --checker steep --write])
  raise out.string unless code == 1 && JSON.parse(out.string.lines.last).dig("result", "verdict") == "refused"
  raise unless ruby.read == source && sig.read == signature

  <<~LEAN
    import TypeArguments
    open TypeArguments
    def original : List Arg := #{before}
    def actual : List Arg := #{actual}
    def missed : List Arg := #{missed}
    def beforeName (n : String) := if n = "::Lib::Old" then "::Lib::New" else n

    theorem complete : original.length = actual.length ∧
        ∀ i : Nat, original[i]?.map (read beforeName) = actual[i]?.map (read id) :=
      preserves "::Lib::Old" "::Lib::New" original actual beforeName id
        (by decide) (by intro n h; simp [beforeName, h]) (by decide)

    example : check "::Lib::Old" "::Lib::New" original missed = false := by decide
    example : original[1]? = actual[1]? := by decide
  LEAN
end
DirectShop.replay(proof, true)
puts "Preserved two arguments across a class rename. Rejected a stale argument and refused deletion."
