# frozen_string_literal: true

require_relative "../support/direct_shop"

module RenameAliasImports
  module_function

  OLD = "::Lib::tea"
  NEW = "::Lib::status"
  ACTIVE = "::Other::saved"
  ROOT = "::tea"
  FILES = {
    "direct" => "use Lib::tea as saved\ntype pair = [saved, Lib::tea]\n",
    "implicit" => "use Lib::tea\ntype single = tea?\n",
    "shadow" => "use Lib::tea as saved\nuse Other::*\ntype stable = saved\n"
  }.freeze

  def snapshot(dir)
    loader = RBS::EnvironmentLoader.new
    loader.add(path: dir.join("sig"))
    env = RBS::Environment.from_loader(loader).resolve_type_names
    declaration = ->(name) { env.type_alias_decls.fetch(RBS::TypeName.parse(name)).decl.type }
    direct = declaration.call("::pair")
    optional = declaration.call("::single")
    shadowed = declaration.call("::stable")
    raise unless direct.is_a?(RBS::Types::Tuple) && direct.types.size == 2 && optional.is_a?(RBS::Types::Optional)
    sites = direct.types.each_with_index.map { |type, index| ["pair.tuple[#{index}]", type.name.to_s] }
    sites << ["single.optional", optional.type.name.to_s]
    sites << ["stable", shadowed.name.to_s]
    bindings = FILES.keys.flat_map do |file|
      _, directives = RBS::Parser.parse_signature(dir.join("sig/#{file}.rbs").read)
      directives.flat_map(&:clauses).grep(RBS::AST::Directives::Use::SingleClause).map do |clause|
        [(clause.new_name || clause.type_name.name).to_s, clause.type_name.absolute!.to_s]
      end
    end
    names = env.type_alias_decls.keys.map(&:to_s) & [OLD, NEW, ROOT, ACTIVE]
    encode = ->(rows) { "[#{rows.map { |key, value| "(#{key.to_json}, #{value.to_json})" }.join(", ")}]" }
    ["⟨#{names.to_json}, #{bindings.map(&:last).to_json}, #{encode.call(sites)}⟩", encode.call(bindings)]
  end

  def experiment(dir)
    %w[lib sig].each { dir.join(_1).mkdir }
    dir.join("Steepfile").write("target :lib do\n  signature 'sig'\n  check 'lib'\nend\n")
    dir.join("lib/items.rb").write("nil\n")
    dir.join("sig/items.rbs").write("type tea = Symbol\nmodule Lib\n  type tea = String\nend\nmodule Other\n  type saved = Integer\nend\n")
    FILES.each { |file, text| dir.join("sig/#{file}.rbs").write(text) }
    original, old_keys = snapshot(dir)

    out = StringIO.new
    status = Tydy::CLI.new(out, $stderr).run(%W[rename-type Lib::tea status --root #{dir} --write])
    raise out.string unless status.zero? && JSON.parse(out.string.lines.last).dig("result", "verdict") == "written"
    expected = {
      "direct" => FILES.fetch("direct").gsub("Lib::tea", "Lib::status"),
      "implicit" => FILES.fetch("implicit").sub("use Lib::tea", "use Lib::status as tea"),
      "shadow" => FILES.fetch("shadow").sub("use Lib::tea", "use Lib::status")
    }
    expected.each { |file, text| raise unless dir.join("sig/#{file}.rbs").read == text }
    actual, new_keys = snapshot(dir)
    dir.join("sig/implicit.rbs").write(expected.fetch("implicit").sub(" as tea", ""))
    captured, lost_keys = snapshot(dir)
    <<~LEAN
      import RenameSites
      open ImportSites
      def oldName := #{OLD.to_json}
      def newName := #{NEW.to_json}
      def change (name : String) := if name = oldName then newName else name
      def original : Snapshot := #{original}
      def actual : Snapshot := #{actual}
      def captured : Snapshot := #{captured}
      theorem preserved : renamed change original actual = true := by decide
      example : renamed change original captured = false := by decide
      example : ("single.optional", newName) ∈ actual.sites ∧ ("single.optional", "::tea") ∈ captured.sites := by decide
      example : ("stable", "::Other::saved") ∈ original.sites ∧ ("stable", "::Other::saved") ∈ actual.sites := by decide
      def oldKeys : List (String × String) := #{old_keys}
      def newKeys : List (String × String) := #{new_keys}
      def lostKeys : List (String × String) := #{lost_keys}
      theorem retained (key : String) : selected newKeys key = (selected oldKeys key).map change := by
        have same : newKeys = retarget change oldKeys := by decide
        rw [same, selected_retarget]
      example : selected lostKeys "tea" = none ∧ selected newKeys "tea" = some newName := by decide
    LEAN
  end
end

abort "usage: rename_alias_imports.rb [--emit]" unless [[], ["--emit"]].include?(ARGV)
proof = Dir.mktmpdir { |dir| RenameAliasImports.experiment(Pathname(dir)) }
DirectShop.replay(proof, true)
puts ARGV.empty? ? "Kept the local keys and checked four resolved references, including a shadowed import." : proof
