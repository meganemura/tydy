# frozen_string_literal: true

# Observe both the maintained signature and a separate generation
# that cannot inherit any edited method declarations from it.
require_relative "../support/direct_shop"

module InlineImports
  module_function

  WILD = "# @rbs use Lib::*"
  OTHER = "# @rbs use Lib::other as tea"
  CASES = [
    [WILD, "tea", "::Lib::tea"],
    ["# @rbs use Lib as Store", "Store::tea", "::Lib::tea"],
    ["#{OTHER}\n#{WILD}", "tea", "::Lib::tea"],
    ["#{WILD}\n#{OTHER}", "tea", "::Lib::other"],
    [WILD, "::tea", "::tea"],
    ["# @rbs use Lib::tea\n#{OTHER}", "tea", "::Lib::other"]
  ].freeze

  def environment(dir)
    loader = RBS::EnvironmentLoader.new
    loader.add(path: dir)
    RBS::Environment.from_loader(loader).resolve_type_names
  end

  def value(env)
    key = RBS::TypeName.parse("::Kept")
    types = RBS::DefinitionBuilder.new(env: env).build_instance(key).methods.fetch(:value).method_types
    raise unless types.one? && types.first.type.return_type.is_a?(RBS::Types::Optional)
    types.first.type.return_type.type.name.to_s
  end

  def snapshot(dir, expected)
    maintained = environment(dir.join("sig"))
    handwritten = value(maintained)
    Dir.mktmpdir do |tmp|
      out, status = Open3.capture2e(Gem.ruby, Gem.bin_path("rbs-inline", "rbs-inline"),
                                   "--output=#{tmp}", "lib", chdir: dir.to_s)
      raise out unless status.success?
      root = Pathname(tmp)
      root.join("aliases.rbs").write(dir.join("sig/items.rbs").read)
      env = environment(root)
      generated = value(env)
      raise [generated, expected].inspect unless generated == expected
      known = (env.type_alias_decls.keys + env.class_decls.keys).map(&:to_s)
      paths = known & %w[::String ::Integer ::Symbol ::Lib ::Lib::tea ::Lib::other ::tea]
      aliases = env.type_alias_decls.transform_keys(&:to_s)
      raise unless aliases.fetch("::tea").decl.type.to_s == "::Integer"
      raise unless aliases.fetch("::Lib::other").decl.type.to_s == "::Symbol"
      local = aliases["::Lib::tea"]
      raise if local && local.decl.type.to_s != "::String"
      directives = [dir.join("sig/consumer.rbs"), root.join("items.rbs")].flat_map do |file|
        RBS::Parser.parse_signature(file.read)[1]
      end
      imports = directives.flat_map(&:clauses).filter_map do |clause|
        clause.type_name.absolute!.to_s if clause.is_a?(RBS::AST::Directives::Use::SingleClause)
      end
      sites = { hand: handwritten, generated: generated, menu: aliases.fetch("::Lib::menu").decl.type.name.to_s }
      pairs = sites.map { |k, v| "(#{k.to_json}, #{v.to_json})" }
      "⟨#{paths.to_json}, #{imports.to_json}, [#{pairs.join(", ")}]⟩"
    end
  end

  def experiment(dir, header, written, resolved, i, imported)
    %w[lib sig].each { dir.join(_1).mkdir }
    dir.join("Steepfile").write("target :lib do\n  signature 'sig'\n  check 'lib'\nend\n")
    code = "# rbs_inline: enabled\n#{header}\nclass Kept\n  # @rbs return: #{written}?\n  def value = nil\nend\n"
    source = "type tea = Integer\nmodule Lib\n  type tea = String\n  type other = Symbol\n  type menu = tea\nend\n"
    use = imported ? header.gsub("# @rbs ", "") + "\n" : ""
    hand = "#{use}class Kept\n  def value: () -> #{imported ? written : resolved}?\nend\n"
    consumer = dir.join("sig/consumer.rbs")
    consumer.write(hand)
    ruby = dir.join("lib/items.rb")
    sig = dir.join("sig/items.rbs")
    ruby.write(code)
    sig.write(source)
    before = snapshot(dir, resolved)
    out = StringIO.new
    status = Tydy::CLI.new(out, $stderr).run(%W[inline-type Lib::tea --write --root #{dir}])
    verdict = JSON.parse(out.string.lines.last).dig("result", "verdict")
    expand = resolved == "::Lib::tea"
    new_hand = expand ? hand.sub("-> #{imported ? written : resolved}?", "-> (::String)?") : hand
    expected = source.sub("  type tea = String\n", "").sub("menu = tea", "menu = (::String)")
    proof = +"namespace Case#{i}\ndef original : Snapshot := #{before}\n"
    if header.include?("use Lib::tea")
      raise out.string unless status == 1 && verdict == "refused" && ruby.read == code && sig.read == source && consumer.read == hand
      sig.write(expected)
      proof << "example : ok original #{snapshot(dir, resolved)} = false := by decide\n"
    else
      raise out.string unless status.zero? && verdict == "written" && sig.read == expected
      raise unless consumer.read == new_hand
      updated = expand ? code.sub("return: #{written}?", "return: (::String)?") : code
      raise unless ruby.read == updated
      after = snapshot(dir, expand ? "::String" : resolved)
      proof << <<~LEAN
        def actual : Snapshot := #{after}
        theorem valid : ok original actual = true := by decide
        example : agree actual "hand" "generated" :=
          agreement "::Lib::tea" "::String" original actual valid "hand" "generated"
            (by intro name; simp [original])
        example (site value : String) :
            (∃ n, (site,n) ∈ original.sites ∧ old n = value) ↔
            (∃ n, (site,n) ∈ actual.sites ∧ current n = value) :=
          (preserves "::Lib::tea" "::String" original actual old current
            (by decide) (by intro n h; simp [old, h]) valid).2.2.2 site value
      LEAN
      if expand && written == "tea"
        ruby.write(code)
        bad = snapshot(dir, header == WILD ? "::tea" : "::Lib::other")
        proof << "example : ok original #{bad} = false := by decide\n"
        if imported
          consumer.write(hand)
          both = snapshot(dir, header == WILD ? "::tea" : "::Lib::other")
          proof << <<~LEAN
            def bothStale : Snapshot := #{both}
            example : agree bothStale "hand" "generated" := by intro name; simp [bothStale]
            example : ok original bothStale = false := by decide
          LEAN
        end
      end
    end
    proof << "end Case#{i}\n"
  end

  def run
    proof = +<<~LEAN
      import InlineImports
      open InlineImports ImportSites
      def current (n : String) :=
        if n = "::tea" then "::Integer" else if n = "::Lib::other" then "::Symbol" else n
      def old (n : String) := if n = "::Lib::tea" then "::String" else current n
      def ok := checkExpansion "::Lib::tea" "::String"
    LEAN
    CASES.product([false, true]).each_with_index do |(args, imported), i|
      proof << Dir.mktmpdir { |d| experiment(Pathname(d), *args, i, imported) }
    end
    DirectShop.replay(proof, true)
    proof
  end
end

abort "usage: inline_imports.rb [--emit]" unless [[], ["--emit"]].include?(ARGV)
proof = InlineImports.run
puts ARGV.empty? ? "Verified ten expansions. Refused two dangling imports and rejected six stale edits." : proof
