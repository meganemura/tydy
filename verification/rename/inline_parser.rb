# frozen_string_literal: true

# Run the command in a private copy. The gem is never the edit target.
require "digest"
require_relative "direct_shop"

module InlineParser
  module_function

  OWNER = "::RBS::InlineParser::Parser"
  CONTEXT = "#{OWNER}::module_context"
  DIAGNOSTIC = "::RBS::InlineParser::Diagnostic::t"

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

  def array_element(type)
    raise unless type.is_a?(RBS::Types::ClassInstance) && type.name.to_s == "::Array" && type.args.one?
    type.args.first
  end

  def sites(env, name)
    builder = RBS::DefinitionBuilder.new(env: env)
    if name == DIAGNOSTIC
      return ["::RBS::InlineParser::Result", OWNER].to_h do |owner|
        methods = builder.build_instance(RBS::TypeName.parse(owner)).methods
        types = methods.fetch(:diagnostics).method_types
        raise unless types.one?
        ["#{owner}#diagnostics.return.Array[0]", array_element(types.first.type.return_type)]
      end
    end
    methods = builder.build_instance(RBS::TypeName.parse(OWNER)).methods
    function = lambda do |method|
      overloads = methods.fetch(method).method_types
      raise unless overloads.one?
      overloads.first.type
    end
    stack = function.call(:module_nesting).return_type
    maybe = function.call(:current_module).return_type
    raise unless maybe.is_a?(RBS::Types::Optional)
    sites = {
      "module_nesting.return.Array[0]" => array_element(stack),
      "current_module.return.optional" => maybe.type,
      "current_module!.return" => function.call(:current_module!).return_type
    }
    %i[push_module_nesting insert_declaration visit_class_or_module_body].each do |method|
      sites["#{method}.required[0]"] = function.call(method).required_positionals.fetch(0).type
    end
    sites
  end

  def snapshot(dir, name)
    calls = Tydy::SteepCalls.check(dir.to_s)
    env = calls.env
    decl = env.type_alias_decls[RBS::TypeName.parse(name)]&.decl
    observed = sites(env, name)
    diagnostics = calls.diagnostics.to_a
    raise unless calls.signature_diagnostics.to_a.empty? && calls.untyped_paths.empty? && calls.each_call.count == 381
    [decl && branches(decl.type), observed.transform_values { branches(_1) }, diagnostics.sort_by(&:to_s)]
  end

  def rows(sites)
    "[#{sites.map { |key, choices| "⟨#{key.to_json}, #{choices.to_json}⟩" }.join(", ")}]"
  end

  # The fixed signature has exactly these whole declaration lines and
  # unambiguous spellings everywhere else. The editor uses the RBS AST.
  def edits(before, name, union)
    lines, reference = name == CONTEXT ? [77..77, "module_context"] : [64..71, "Diagnostic::t"]
    cut = before.lines[(lines.first - 1)...lines.last].join
    pieces = []
    rest = before
    pattern = Regexp.union(cut, /\b#{Regexp.escape(reference)}\b/)
    while (match = rest.match(pattern))
      pieces << [match.pre_match, match[0], match[0] == cut ? "" : union]
      rest = match.post_match
    end
    raise unless pieces.count { _1[1] == cut } == 1 && pieces.size == (name == CONTEXT ? 7 : 3)
    [pieces, rest]
  end

  # Parse a string without executing it. Each omitted branch has a real
  # representative in this parser result, including the diagnostic that
  # can disappear from Result#diagnostics without an extra Steep error.
  def witness(name)
    text = "module Items\nend\nChoice = object() #: class-alias\n"
    buffer = RBS::Buffer.new(name: "items.rb", content: text)
    result = RBS::InlineParser.parse(buffer, Prism.parse(text))
    values = name == CONTEXT ? result.declarations : result.diagnostics
    raise unless values.one?
    "::#{values.first.class.name}"
  end

  def experiment(dir, name)
    project(dir)
    sig = dir.join("sig/inline_parser.rbs")
    code = dir.join("lib/inline_parser.rb")
    before = sig.read
    source = code.read
    raise unless Digest::SHA256.hexdigest(before) == "91d919e68fd1032cd149a1fd9be40b53e4dac8fc9919e09fe9a3cbaa712a948b"
    raise unless Digest::SHA256.hexdigest(source) == "4087bba362bc714a0e3e418eb8efd16d3cf82c487694ad0d07e0aecdff8111a1"
    members, original, diagnostics = snapshot(dir, name)
    raise unless diagnostics.size == 9 && diagnostics.all? { |_, d| d["code"] == "Ruby::MethodDefinitionMissing" }
    if name == CONTEXT
      raise unless members == %w[::RBS::AST::Ruby::Declarations::ClassDecl ::RBS::AST::Ruby::Declarations::ModuleDecl]
    else
      raise unless members.uniq.size == 13 && members.all? { _1.start_with?("::RBS::InlineParser::Diagnostic::") }
    end
    raise unless original.values.uniq == [[name]]

    out = StringIO.new
    status = Tydy::CLI.new(out, $stderr).run(%W[inline-type #{name} --root #{dir} --write])
    raise out.string unless status.zero? && JSON.parse(out.string.lines.last).dig("result", "verdict") == "written"
    union = "(#{members.join(" | ")})"
    pieces, rest = edits(before, name, union)
    expected = pieces.map { |gap, _, replacement| gap + replacement }.join + rest
    written = sig.read
    raise unless written == expected && code.read == source
    decl, actual, observed = snapshot(dir, name)
    raise unless decl.nil? && observed == diagnostics

    # Drop a branch at exactly one return site and rebuild from that file.
    if name == CONTEXT
      sig.write(expected.sub("current_module!: () -> #{union}", "current_module!: () -> #{members.first}"))
      changed = "current_module!.return"
    else
      sig.write(expected.sub(union, "(#{members.take(12).join(" | ")})"))
      changed = "::RBS::InlineParser::Result#diagnostics.return.Array[0]"
    end
    _, broken, extra = snapshot(dir, name)
    added = name == CONTEXT ? ["Ruby::MethodBodyTypeMismatch"] : []
    raise unless (diagnostics - extra).empty?
    raise unless (extra - diagnostics).map { |_, d| d["code"] } == added
    raise unless broken == actual.merge(changed => members[0...-1])
    sample = witness(name)
    raise unless members.last == sample
    adjacent = expected.sub("def type_fingerprint: () -> untyped", "def type_fingerprint: () -> void")
    <<~LEAN
      namespace #{name == CONTEXT ? "Context" : "Diagnostic"}
      def removed := #{name.to_json}
      def members : List String := #{members.to_json}
      def original : List Site := #{rows(original)}
      def actual : List Site := #{rows(actual)}
      def broken : List Site := #{rows(broken)}
      example (key : String) (accepts : String → Prop) :
          permits original key (fun t => if t = removed then ∃ m ∈ members, accepts m else accepts t)
            ↔ permits actual key accepts :=
        preserves removed members original actual (by decide) key accepts
      example : check removed members original broken = false := by decide
      example : permits actual #{changed.to_json} (· = #{sample.to_json}) ∧
          ¬ permits broken #{changed.to_json} (· = #{sample.to_json}) := by
        unfold permits
        decide +kernel
      def edits : List Edit := [#{pieces.map { |p| "⟨#{p.map(&:to_json).join(", ")}⟩" }.join(",\n    ")}]
      def rest := #{rest.to_json}
      def source := #{before.to_json}
      def output := #{written.to_json}
      example : render Edit.replacement rest edits ≠ #{adjacent.to_json} := by decide +kernel
      example : write edits 0 (bytes source) = bytes output := by
        have hs : source = render Edit.original rest edits := by decide +kernel
        have ho : output = render Edit.replacement rest edits := by decide +kernel
        rw [hs, ho]
        simpa using write_exact edits "" rest
      end #{name == CONTEXT ? "Context" : "Diagnostic"}
    LEAN
  end
end

abort "usage: inline_parser.rb [--emit]" unless [[], ["--emit"]].include?(ARGV)
proof = +"import AliasUnion\nimport SignatureBytes\nopen AliasUnion SignatureBytes\n"
[InlineParser::CONTEXT, InlineParser::DIAGNOSTIC].each do |name|
  proof << Dir.mktmpdir { |dir| InlineParser.experiment(Pathname(dir), name) }
end
DirectShop.replay(proof, true)
puts ARGV.empty? ? "Checked eight RBS InlineParser sites, two missing branches and two neighboring edits." : proof
