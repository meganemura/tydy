# frozen_string_literal: true

# Removing Lib::tea can expose the root alias tea. Compare each bound
# with the result of expanding the selected alias in its original scope.
require_relative "../support/direct_shop"

module InlineBound
  module_function

  CASES = [
    ["X < tea", "X < tea"],
    ["X > tea", "X > tea"],
    ["X = tea", "X < tea"],
    ["X > Array[tea]", "X < tea"]
  ].freeze

  def names(node)
    return [] unless node
    raise unless node.is_a?(RBS::Types::ClassInstance) || node.is_a?(RBS::Types::Alias)
    raise unless node.args.size <= 1 && node.name.absolute?
    [node.name.to_s] + names(node.args.first)
  end

  def row(param)
    [names(param.upper_bound_type), names(param.lower_bound_type), names(param.default_type), []]
  end

  def environment(dir, original)
    loader = RBS::EnvironmentLoader.new
    loader.add(path: dir)
    env = RBS::Environment.from_loader(loader).resolve_type_names
    aliases = env.type_alias_decls
    raise unless aliases.fetch(RBS::TypeName.parse("::tea")).decl.type.to_s == "::Integer"
    local = aliases[RBS::TypeName.parse("::Lib::tea")]
    raise unless (original ? local&.decl&.type&.to_s == "::String" : !local)
    env
  end

  def method_type(env)
    key = RBS::TypeName.parse("::Lib::Kept")
    types = RBS::DefinitionBuilder.new(env: env).build_instance(key).methods.fetch(:value).method_types
    raise unless types.one?
    types.first
  end

  def method_row(env)
    type = method_type(env)
    raise unless type.type_params.one? && type.type.return_type.to_s == "X?"
    row(type.type_params.first)
  end

  def observe(dir, original)
    env = environment(dir.join("sig"), original)
    cup = env.type_alias_decls.fetch(RBS::TypeName.parse("::Lib::cup")).decl
    raise unless cup.type_params.one?
    handwritten = method_row(env)
    generated = method_row(regenerated(dir, original))
    [row(cup.type_params.first), handwritten, generated]
  end

  def regenerated(dir, original)
    # Regenerate into a separate environment with exactly the same
    # alias declarations. No handwritten method can mask a stale bound.
    Dir.mktmpdir do |tmp|
      out, status = Open3.capture2e(Gem.ruby, Gem.bin_path("rbs-inline", "rbs-inline"),
                                   "--output=#{tmp}", "lib", chdir: dir.to_s)
      raise out unless status.success?
      aliases = "type tea = Integer\n"
      aliases += "module Lib\n  type tea = String\nend\n" if original
      Pathname(tmp).join("aliases.rbs").write(aliases)
      environment(Pathname(tmp), original)
    end
  end

  def experiment(dir, cup, bound)
    %w[lib sig].each { dir.join(_1).mkdir }
    dir.join("Steepfile").write("target :lib do\n  signature 'sig'\n  check 'lib'\nend\n")
    type = "[#{bound}] () -> X?"
    code = "# rbs_inline: enabled\nmodule Lib\n  class Kept\n    #: #{type}\n    def value = nil\n  end\nend\n"
    source = "type tea = Integer\nmodule Lib\n  type tea = String\n  type cup[#{cup}] = X\n  class Kept\n    def value: #{type}\n  end\nend\n"
    ruby = dir.join("lib/items.rb")
    sig = dir.join("sig/items.rbs")
    ruby.write(code)
    sig.write(source)
    before = observe(dir, true)
    raise unless before[1] == before[2] && before.flatten.count("::Lib::tea") == 3
    out = StringIO.new
    status = Tydy::CLI.new(out, $stderr).run(%W[inline-type Lib::tea --write --root #{dir}])
    raise out.string unless status.zero? && JSON.parse(out.string.lines.last).dig("result", "verdict") == "written"
    updated = type.sub("tea", "(::String)")
    partial = source.sub("  type tea = String\n", "").sub(type, updated)
    raise unless sig.read == partial.sub(cup, cup.sub("tea", "(::String)")) && ruby.read == code.sub(type, updated)
    after = observe(dir, false)
    # Restore the two missed references while retaining the correct
    # handwritten method and removing the alias as in the old edit.
    ruby.write(code)
    sig.write(partial)
    stale = observe(dir, false)
    raise unless stale[1] == after[1] && stale.flatten.count("::tea") == 2
    [before, after, stale].map do |rows|
      "[" + rows.map { |fields| "⟨#{fields.map(&:to_json).join(", ")}⟩" }.join(", ") + "]"
    end
  end

  def run
    proof = +<<~LEAN
      import InlineBound
      open InlineBound ParameterSites
      def afterName (n : String) := if n = "::tea" then "::Integer" else n
      def beforeName (n : String) := if n = "::Lib::tea" then "::String" else afterName n
    LEAN
    CASES.each_with_index do |args, i|
      before, after, stale = Dir.mktmpdir { |tmp| experiment(Pathname(tmp), *args) }
      proof << <<~LEAN
        namespace Case#{i}
        def original : List Row := #{before}
        def actual : List Row := #{after}
        def partialEdit : List Row := #{stale}
        example (i : Nat) (r : Role) (d : Nat) :
            (original[i]?.map fun p => (read p r)[d]?.map beforeName) =
            (actual[i]?.map fun p => (read p r)[d]?.map afterName) :=
          preserves original actual "::Lib::tea" "::String" beforeName afterName
            (by decide) (by intro name h; simp [beforeName, h]) (by decide) i r d
        example : original.map (applyName beforeName) ≠ partialEdit.map (applyName afterName) := by decide
        end Case#{i}
      LEAN
    end
    DirectShop.replay(proof, true)
    proof
  end
end

if $PROGRAM_NAME == __FILE__
  abort "usage: inline_bound.rb [--emit]" unless [[], ["--emit"]].include?(ARGV)
  proof = InlineBound.run
  puts ARGV.empty? ? "Checked four expansions across declarations, handwritten methods and regenerated methods." : proof
end
