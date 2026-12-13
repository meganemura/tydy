# frozen_string_literal: true

require_relative "../support/direct_shop"

module ImportSites
  module_function

  ITEMS = "module Lib\n  class Gone\n  end\n  class Other\n  end\nend\nclass Gone\nend\n"
  DELETED = ITEMS.sub("  class Gone\n  end\n", "")
  # Directives, return type or bound, old target, proposed target, allowed
  CASES = [
    ["use Lib::*", "Gone", "::Lib::Gone", "::Gone", false],
    ["use Lib::Other as Gone\nuse Lib::*", "Gone", "::Lib::Gone", "::Lib::Other", false],
    ["use Lib::*\nuse Lib::Other as Gone", "Gone", "::Lib::Other", "::Lib::Other", true],
    ["use Lib::*", "::Gone", "::Gone", "::Gone", true],
    ["use Lib::Gone as Saved", "::Gone", "::Gone", "::Gone", false],
    ["use Lib::Gone\nuse Lib::Other as Gone", "Gone", "::Lib::Other", "::Lib::Other", false],
    ["use Lib::Gone as Saved", "Saved", "::Lib::Gone", "::Lib::Gone", false],
    ["use Lib::*", "[X < Gone] () -> X?", "::Lib::Gone", "::Gone", false]
  ].freeze

  # Rebuild the environment independently at each endpoint. An explicit
  # use can still yield a fully qualified name after its target disappears.
  def snapshot(dir, bound, target)
    loader = RBS::EnvironmentLoader.new
    loader.add(path: dir.join("sig"))
    env = RBS::Environment.from_loader(loader).resolve_type_names
    builder = RBS::DefinitionBuilder.new(env: env)
    methods = builder.build_instance(RBS::TypeName.parse("::Kept")).methods
    sites = %i[value stable].map do |name|
      types = methods.fetch(name).method_types
      raise unless types.one?
      type = types.first
      upper = bound && name == :value
      node = upper ? type.type_params.fetch(0).upper_bound_type : type.type.return_type.type
      raise unless node.is_a?(RBS::Types::ClassInstance) && node.name.to_s == (name == :value ? target : "::Gone")
      %Q[("Kept##{name}/#{upper ? "bound" : "return"}", #{node.name.to_s.to_json})]
    end
    directives = RBS::Parser.parse_signature(dir.join("sig/consumer.rbs").read)[1]
    imports = directives.flat_map(&:clauses).grep(RBS::AST::Directives::Use::SingleClause).map { _1.type_name.absolute!.to_s }
    known = env.class_decls.keys.map(&:to_s) & %w[::Lib ::Lib::Gone ::Lib::New ::Lib::Other ::Gone]
    "⟨#{known.to_json}, #{imports.to_json}, [#{sites.join(", ")}]⟩"
  end

  def experiment(dir, header, name, old, new_name, allowed)
    %w[lib sig].each { dir.join(_1).mkdir }
    dir.join("Steepfile").write("target :lib do\n  signature 'sig'\n  check 'lib'\nend\n")
    body = "class Kept\n  def value = nil\n  def stable = nil\nend\n"
    bound = name.start_with?("[")
    consumer = "#{header}\nclass Kept\n  def value: #{bound ? name : "() -> #{name}?"}\n  def stable: () -> ::Gone?\nend\n"
    dir.join("lib/items.rb").write(ITEMS + body)
    dir.join("sig/items.rbs").write(ITEMS)
    dir.join("sig/consumer.rbs").write(consumer)
    before = snapshot(dir, bound, old)
    out = StringIO.new
    status = Tydy::CLI.new(out, $stderr).run(%W[delete-class Lib::Gone --write --root #{dir} --checker steep])
    result = JSON.parse(out.string.lines.last).fetch("result")
    raise out.string unless [status, result["verdict"]] == (allowed ? [0, "written"] : [1, "refused"])
    expected = allowed ? DELETED : ITEMS
    raise unless dir.join("lib/items.rb").read == expected + body && dir.join("sig/items.rbs").read == expected
    raise unless dir.join("sig/consumer.rbs").read == consumer
    # Recreate a rejected deletion in the disposable RBS directory only.
    dir.join("sig/items.rbs").write(DELETED) unless allowed
    [before, snapshot(dir, bound, new_name)]
  end

  def run
    proof = +"import ImportSites\nopen ImportSites\n"
    CASES.each_with_index do |args, i|
      before, after = Dir.mktmpdir { |tmp| experiment(Pathname(tmp), *args) }
      _, _, old, new_name, allowed = args
      proof << <<~LEAN
        namespace Case#{i}
        def original : Snapshot := #{before}
        def proposed : Snapshot := #{after}
        theorem checked : check original proposed = #{allowed} := by decide
      LEAN
      if allowed
        proof << <<~LEAN
          theorem absent : "::Lib::Gone" ∉ original.imports ∧ ∀ site, (site, "::Lib::Gone") ∉ original.sites :=
            unreferenced original proposed "::Lib::Gone" (by decide) checked
          example : check original { proposed with sites := proposed.sites.drop 1 } = false := by decide
          example : check original { proposed with sites := proposed.sites ++ proposed.sites } = false := by decide
        LEAN
      elsif old == new_name
        proof << <<~LEAN
          example : original.sites = proposed.sites := by decide
          example : "::Lib::Gone" ∈ proposed.imports ∧ "::Lib::Gone" ∉ proposed.known := by decide
        LEAN
      else
        proof << "example : original.sites ≠ proposed.sites := by decide\n"
      end
      proof << "end Case#{i}\n"
    end
    DirectShop.replay(proof, true)
    proof
  end
end

if $PROGRAM_NAME == __FILE__
  abort "usage: import_sites.rb [--emit]" unless [[], ["--emit"]].include?(ARGV)
  proof = ImportSites.run
  puts ARGV.empty? ? "RBS imports: two checked deletions, six refusals and eight resolved comparisons" : proof
end
