# frozen_string_literal: true

# Compare explicit type arguments even when pick always returns nil.
require_relative "type_applications"

module ArgumentExpansion
  module_function

  CASES = [
    ["tea, ::tea", "::String, ::tea"],
    ["::tea, tea", "::tea, ::String"],
    ["Array[tea], tea?", "Array[(::String)], (::String)?"]
  ].freeze

  def encode(text)
    node = RBS::Parser.parse_type(text, require_eof: true)
    frames = []
    loop do
      case node
      when RBS::Types::ClassInstance
        break if node.args.empty?
        raise unless node.name.to_s == "::Array" && node.args.one?
        frames << ".array"
        node = node.args.first
      when RBS::Types::Union
        raise unless node.types.size == 2 && node.types.last.is_a?(RBS::Types::Bases::Nil)
        frames << ".optional"
        node = node.types.first
      when RBS::Types::Alias
        raise unless node.args.empty?
        break
      else
        raise "unsupported argument: #{text}"
      end
    end
    raise unless %w[::String ::Lib::tea ::tea].include?(node.name.to_s)
    "⟨[#{frames.join(', ')}], #{node.name.to_s.to_json}⟩"
  end

  def observed(dir)
    "[" + TypeApplications.observe(dir).map { encode(_1) }.join(", ") + "]"
  end

  def experiment(dir, args, expected, i)
    %w[lib sig].each { dir.join(_1).mkdir }
    dir.join("Steepfile").write("target :lib do\n  signature 'sig'\n  check 'lib'\nend\n")
    ruby = dir.join("lib/items.rb")
    sig = dir.join("sig/items.rbs")
    source = "module Lib\n  class Kept\n    def pick = nil\n    def value\n      pick() # $ #{args}\n    end\n  end\nend\n"
    declaration = "type tea = Integer\nmodule Lib\n  type tea = String\n  type menu = tea\n  class Kept\n    def pick: [A, B] () -> nil\n    def value: () -> nil\n  end\nend\n"
    ruby.write(source)
    sig.write(declaration)
    before = observed(dir)
    out = StringIO.new
    code = Tydy::CLI.new(out, $stderr).run(%W[inline-type Lib::tea --write --root #{dir}])
    raise out.string unless code.zero? && JSON.parse(out.string.lines.last).dig("result", "verdict") == "written"
    raise unless ruby.read == source.sub(args, expected)
    raise unless sig.read == declaration.sub("  type tea = String\n", "").sub("menu = tea", "menu = (::String)")
    after = observed(dir)
    ruby.write(source)
    stale = observed(dir)
    proof = <<~LEAN
      namespace Case#{i}
      def original : List Arg := #{before}
      def actual : List Arg := #{after}
      def stale : List Arg := #{stale}
      example : original.length = 2 ∧ actual.length = 2 := by decide
      example (i : Nat) : original[i]?.map (read old) = actual[i]?.map (read current) :=
        (preserves "::Lib::tea" "::String" original actual old current
          (by decide) (by intro name h; simp [old, h]) (by decide)).2 i
      example : original.map (read old) ≠ stale.map (read current) := by decide
    LEAN
    if i.zero?
      ruby.write(source.sub(args, "(::String), ::tea"))
      proof << <<~LEAN
        def shortened : List Arg := #{observed(dir)}
        example : shortened.length = 1 ∧ check "::Lib::tea" "::String" original shortened = false := by decide
      LEAN
    end
    proof << "end Case#{i}\n"
  end

  def run
    proof = +<<~LEAN
      import TypeArguments
      open TypeArguments
      def current (n : String) := if n = "::tea" then "::Integer" else n
      def old (n : String) := if n = "::Lib::tea" then "::String" else current n
    LEAN
    CASES.each_with_index { |args, i| proof << Dir.mktmpdir { |d| experiment(Pathname(d), *args, i) } }
    DirectShop.replay(proof, true)
    proof
  end
end

abort "usage: type_arguments.rb [--emit]" unless [[], ["--emit"]].include?(ARGV)
proof = ArgumentExpansion.run
puts ARGV.empty? ? "Verified six explicit arguments. Rejected three stale lists and one truncated list." : proof
