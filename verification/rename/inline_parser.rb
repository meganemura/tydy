# frozen_string_literal: true

# Run the command in a private copy. The gem is never the edit target.
require "digest"
require_relative "direct_shop"

module InlineParser
  module_function

  OWNER = "::RBS::InlineParser::Parser"
  NAME = "#{OWNER}::module_context"

  def project(dir)
    gem = Pathname(Gem.loaded_specs.fetch("rbs").full_gem_path)
    FileUtils.cp_r(gem.join("sig"), dir)
    dir.join("lib").mkdir
    FileUtils.cp(gem.join("lib/rbs/inline_parser.rb"), dir.join("lib"))
    dir.join("Steepfile").write(<<~STE)
      target :lib do
        signature "sig"
        check "lib"
        library "pathname", "json", "logger", "monitor", "tsort", "uri", "dbm", "pstore", "singleton", "shellwords", "fileutils", "find", "digest", "prettyprint", "yaml", "psych", "securerandom", "prism", "strscan", "optparse", "rdoc", "ripper", "pp"
      end
    STE
  end

  def branches(type)
    types = type.is_a?(RBS::Types::Union) ? type.types : [type]
    types.map do |t|
      raise unless (t.is_a?(RBS::Types::Alias) || t.is_a?(RBS::Types::ClassInstance)) && t.args.empty?
      t.name.to_s
    end
  end

  def snapshot(dir)
    calls = Tydy::SteepCalls.check(dir.to_s)
    env = calls.env
    decl = env.type_alias_decls[RBS::TypeName.parse(NAME)]&.decl
    methods = RBS::DefinitionBuilder.new(env: env).build_instance(RBS::TypeName.parse(OWNER)).methods
    function = lambda do |name|
      overloads = methods.fetch(name).method_types
      raise unless overloads.one?
      overloads.first.type
    end
    stack = function.call(:module_nesting).return_type
    maybe = function.call(:current_module).return_type
    raise unless stack.is_a?(RBS::Types::ClassInstance) && stack.name.to_s == "::Array" && stack.args.one?
    raise unless maybe.is_a?(RBS::Types::Optional)
    sites = {
      "module_nesting.return.Array[0]" => stack.args.first,
      "current_module.return.optional" => maybe.type,
      "current_module!.return" => function.call(:current_module!).return_type
    }
    %i[push_module_nesting insert_declaration visit_class_or_module_body].each do |name|
      sites["#{name}.required[0]"] = function.call(name).required_positionals.fetch(0).type
    end
    diagnostics = calls.diagnostics.to_a
    raise unless calls.signature_diagnostics.to_a.empty? && calls.untyped_paths.empty? && calls.each_call.count == 381
    [decl && branches(decl.type), sites.transform_values { branches(_1) }, diagnostics.sort_by(&:to_s)]
  end

  def rows(sites)
    "[#{sites.map { |key, choices| "⟨#{key.to_json}, #{choices.to_json}⟩" }.join(", ")}]"
  end

  def experiment(dir)
    project(dir)
    sig = dir.join("sig/inline_parser.rbs")
    code = dir.join("lib/inline_parser.rb")
    before = sig.read
    source = code.read
    raise unless Digest::SHA256.hexdigest(before) == "91d919e68fd1032cd149a1fd9be40b53e4dac8fc9919e09fe9a3cbaa712a948b"
    raise unless Digest::SHA256.hexdigest(source) == "4087bba362bc714a0e3e418eb8efd16d3cf82c487694ad0d07e0aecdff8111a1"
    members, original, diagnostics = snapshot(dir)
    raise unless diagnostics.size == 9 && diagnostics.all? { |_, d| d["code"] == "Ruby::MethodDefinitionMissing" }
    raise unless members == %w[::RBS::AST::Ruby::Declarations::ClassDecl ::RBS::AST::Ruby::Declarations::ModuleDecl]
    raise unless original.values.uniq == [[NAME]]

    out = StringIO.new
    status = Tydy::CLI.new(out, $stderr).run(%W[inline-type #{NAME} --root #{dir} --write])
    raise out.string unless status.zero? && JSON.parse(out.string.lines.last).dig("result", "verdict") == "written"
    union = "(#{members.join(" | ")})"
    expected = before.sub("      type module_context = Declarations::ClassDecl | Declarations::ModuleDecl\n", "")
                     .gsub(/\bmodule_context\b/, union)
    raise unless sig.read == expected && code.read == source
    decl, actual, observed = snapshot(dir)
    raise unless decl.nil? && observed == diagnostics

    # Drop a branch at exactly one return site and rebuild from that file.
    sig.write(expected.sub("current_module!: () -> #{union}", "current_module!: () -> #{members.first}"))
    _, broken, extra = snapshot(dir)
    raise unless (extra - diagnostics).map { |_, d| d["code"] } == ["Ruby::MethodBodyTypeMismatch"]
    raise unless broken == actual.merge("current_module!.return" => [members.first])
    <<~LEAN
      import AliasUnion
      open AliasUnion
      def removed := #{NAME.to_json}
      def members : List String := #{members.to_json}
      def original : List Site := #{rows(original)}
      def actual : List Site := #{rows(actual)}
      def broken : List Site := #{rows(broken)}
      example (key : String) (accepts : String → Prop) :
          permits original key (fun t => if t = removed then ∃ m ∈ members, accepts m else accepts t)
            ↔ permits actual key accepts :=
        preserves removed members original actual (by decide) key accepts
      example : check removed members original broken = false := by decide
    LEAN
  end
end

abort "usage: inline_parser.rb [--emit]" unless [[], ["--emit"]].include?(ARGV)
proof = Dir.mktmpdir { |dir| InlineParser.experiment(Pathname(dir)) }
DirectShop.replay(proof, true)
puts ARGV.empty? ? "Verified six RBS 4.3.0 InlineParser sites and rejected a missing union branch." : proof
