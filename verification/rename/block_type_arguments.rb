# frozen_string_literal: true

require_relative "type_applications"

SIGNATURE = <<~RBS
  class Basket
    def sizes: (Array[String]) -> Array[Integer]
  end
RBS

ATTACHED = <<~RUBY
  class Basket
    def sizes(names)
      names.map( # $ Integer
        &:size
      )
    end
  end
RUBY

DETACHED = <<~RUBY
  class Basket
    def sizes(names)
      names.map(
        &:size
      ) # $ String
    end
  end
RUBY

def observed(dir)
  values = TypeApplications.observe_all(dir)
  raise values.inspect if values.size > 1
  values.first || []
end

def execute(source)
  container = Module.new
  container.module_eval(source)
  container.const_get(:Basket, false).new.sizes(["tea", "🍵", ""])
end

def arguments(names)
  "[#{names.map { |name| "⟨[], #{name.to_json}⟩" }.join(", ")}]"
end

def block_replay(dir, source, original)
  %w[lib sig].each { dir.join(_1).mkdir }
  dir.join("Steepfile").write("target :lib do\n  signature 'sig'\n  check 'lib'\nend\n")
  dir.join("sig/items.rbs").write(SIGNATURE)
  ruby = dir.join("lib/items.rb")
  ruby.write(source)
  before = observed(dir)
  expected = execute(source)
  out = StringIO.new
  status = Tydy::CLI.new(out, $stderr).run(%W[block lib/items.rb:4 size --root #{dir} --checker steep --write])
  raise out.string unless status.zero? && JSON.parse(out.string.lines.last).dig("result", "verdict") == "written"
  after = observed(dir)
  raise [before, after].inspect unless before == original && after == original
  raise "the array result changed" unless execute(ruby.read) == expected
  previous_editor = if original.empty?
    "names.map { _1.size } # $ String"
  else
    "names.map { _1.size }"
  end
  ruby.write(source.sub(/names\.map\(.*?\)(?: # \$ String)?/m, previous_editor))
  missed = observed(dir)
  [before, after, missed]
end

proof = +"import TypeArguments\nopen TypeArguments\n"
[[ATTACHED, ["::Integer"]], [DETACHED, []]].each_with_index do |(source, original), i|
  before, after, missed = Dir.mktmpdir("tydy-block-type-arguments") do |tmp|
    block_replay(Pathname(tmp), source, original)
  end
  expected_miss = original.empty? ? ["::String"] : []
  raise missed.inspect unless missed == expected_miss
  proof << <<~LEAN
    namespace Case#{i}
    def before : List Arg := #{arguments(before)}
    def actual : List Arg := #{arguments(after)}
    def stale : List Arg := #{arguments(missed)}
    example : ∀ i : Nat, before[i]? = actual[i]? := by
      have same : before = actual := by decide
      simp [same]
    example : before ≠ stale := by decide
    end Case#{i}
  LEAN
end
DirectShop.replay(proof, true)
puts "Preserved attached and detached arguments in two block edits. Rejected both collapsed controls."
