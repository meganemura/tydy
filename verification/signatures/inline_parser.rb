# frozen_string_literal: true

# Run the command in a private copy. The gem is never the edit target.
require "digest"
require_relative "../support/direct_shop"

module InlineParser
  module_function

  OWNER = "::RBS::InlineParser::Parser"
  CONTEXT = "#{OWNER}::module_context"
  RENAMED_CONTEXT = "#{OWNER}::parser_context"
  DIAGNOSTIC = "::RBS::InlineParser::Diagnostic::t"
  BODY_NODE = "#{OWNER}::body_node"

  # The lemmas that unfold the lines. Without String.reduceAppend, so simp
  # never joins two literals into one long literal. A proof uses only some
  # of them, so the proof turns the unused simp argument linter off.
  LINES = "String.join_cons, String.join_nil, String.append_assoc, String.append_empty, String.empty_append"

  def project(dir, ruby = "inline_parser.rb")
    gem = Pathname(Gem.loaded_specs.fetch("rbs").full_gem_path)
    FileUtils.cp_r(gem.join("sig"), dir)
    dir.join("lib").mkdir
    FileUtils.cp(gem.join("lib/rbs", ruby), dir.join("lib"))
    dir.join("Steepfile").write(<<~STE)
      target :lib do
        signature "sig"
        check "lib"
        library "pathname", "json", "logger", "monitor", "tsort", "uri", "dbm", "pstore", "singleton", "shellwords", "fileutils", "find", "digest", "prettyprint", "yaml", "psych", "securerandom", "prism", "strscan", "optparse", "rdoc", "ripper", "pp"
      end
    STE
  end

  # Lean 4.36 reduces a string literal one character at a time, and a whole
  # signature file runs out of kernel stack (Lean 4.24 checked it in 10 s;
  # 4.36 needs 14 GB). So each text is written as the lines it holds, cut
  # at the edit boundaries, and the proofs compare lines, never whole files.
  def text(*parts) = "String.join #{parts.flat_map(&:lines).to_json}"

  def lean_edits(pieces) = "[#{pieces.map { |p| "⟨#{p.map { text(_1) }.join(", ")}⟩" }.join(",\n    ")}]"

  def original_text(pieces, rest) = text(*pieces.flat_map { |gap, original, _| [gap, original] }, rest)

  def replaced_text(pieces, rest) = text(*pieces.flat_map { |gap, _, replacement| [gap, replacement] }, rest)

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
    raise unless pieces.flat_map { |gap, original, _| [gap, original] }.join + rest == before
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
near = ["def type_fingerprint: () -> untyped", "def type_fingerprint: () -> void"]
lines = pieces.flat_map { |gap, _, replacement| [gap, replacement] }.push(rest).flat_map(&:lines)
hit = lines.index { _1.include?(near[0]) }
raise unless hit && lines.count { _1.include?(near[0]) } == 1 && lines.join == expected
adjacent = lines.dup.tap { _1[hit] = _1[hit].sub(*near) }
raise unless adjacent.join == expected.sub(*near)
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
      def edits : List Edit := #{lean_edits(pieces)}
      def rest := #{text(rest)}
      def source := #{original_text(pieces, rest)}
      def output := #{replaced_text(pieces, rest)}
      example : render Edit.replacement rest edits ≠ String.join #{adjacent.to_json} := by
        simp only [render, edits, rest, #{LINES}, ne_eq, String.append_right_inj,
          String.append_left_inj, String.reduceEq, not_false_eq_true]
      example : write edits 0 (bytes source) = bytes output := by
        have hs : source = render Edit.original rest edits := by simp only [source, render, edits, rest, #{LINES}]
        have ho : output = render Edit.replacement rest edits := by simp only [output, render, edits, rest, #{LINES}]
        rw [hs, ho]
        simpa using write_exact edits "" rest
      end #{name == CONTEXT ? "Context" : "Diagnostic"}
    LEAN
  end

  def body_node_snapshot(dir, site)
    calls = Tydy::SteepCalls.check(dir.to_s)
    raise unless calls.signature_diagnostics.to_a.empty? && calls.untyped_paths.empty? && calls.each_call.count == 381
    env = calls.env
    body_node = env.type_alias_decls[RBS::TypeName.parse(BODY_NODE)]&.decl&.type
    methods = RBS::DefinitionBuilder.new(env: env).build_instance(RBS::TypeName.parse(OWNER)).methods
    types = methods.fetch(:visit_class_or_module_body).method_types
    raise unless types.one?
    parameter = types.first.type.required_positionals.fetch(1).type
    [body_node && branches(body_node), { site => branches(parameter) }, calls.diagnostics.to_a.sort_by(&:to_s)]
  end

  def write_alias_change(dir, *args)
    out = StringIO.new
    status = Tydy::CLI.new(out, $stderr).run([*args, "--root", dir.to_s, "--write"])
    raise out.string unless status.zero? && JSON.parse(out.string.lines.last).dig("result", "verdict") == "written"
  end

  def roundtrip(dir)
    project(dir)
    site = "visit_class_or_module_body.required[1]"
    sig = dir.join("sig/inline_parser.rbs")
    code = dir.join("lib/inline_parser.rb")
    before, ruby = sig.read, code.read
    raise unless Digest::SHA256.hexdigest(before) == "91d919e68fd1032cd149a1fd9be40b53e4dac8fc9919e09fe9a3cbaa712a948b"
    lines = before.lines
    header = lines.take(76).join
    selected = "Prism::ClassNode | Prism::ModuleNode"
    member = lines.fetch(112)
    raise unless lines.fetch(75) == "    class Parser < Prism::Visitor\n" && member.index(selected) == 55
    gap = lines[76...112].join + member[0...55]
    rest = member[(55 + selected.size)..] + lines.drop(113).join

    absent, original_sites, diagnostics = body_node_snapshot(dir, site)
    members = original_sites.fetch(site)
    raise unless absent.nil? && members == %w[::Prism::ClassNode ::Prism::ModuleNode] && diagnostics.size == 9
    declaration = "      type body_node = #{members.join(" | ")}\n"
    qualified = "(#{members.join(" | ")})"
    introduced = [[header, "", declaration], [gap, selected, BODY_NODE]]
    removed = [[header, declaration, ""], [gap, BODY_NODE, qualified]]
    write_alias_change(dir, "extract-type", "sig/inline_parser.rbs:113:56", "body_node")
    intermediate = sig.read
    binding, alias_sites, observed = body_node_snapshot(dir, site)
    raise unless binding == members && observed == diagnostics && alias_sites == { site => [BODY_NODE] }
    write_alias_change(dir, "inline-type", BODY_NODE)
    after = sig.read
    missing, actual_sites, observed = body_node_snapshot(dir, site)
    raise unless missing.nil? && actual_sites == original_sites && observed == diagnostics && code.read == ruby

    raise unless introduced.flat_map { |g, o, _| [g, o] }.join + rest == before
    raise unless introduced.flat_map { |g, _, r| [g, r] }.join + rest == intermediate
    raise unless removed.flat_map { |g, o, _| [g, o] }.join + rest == intermediate
    raise unless removed.flat_map { |g, _, r| [g, r] }.join + rest == after
    mutant = { site => [members.first] }
    module_node = Prism.parse("module Example\nend\n").value.statements.body.fetch(0)
    sample = "::#{module_node.class.name}"
    raise unless members.last == sample
    <<~LEAN
      namespace Roundtrip
      def name := #{BODY_NODE.to_json}
      def members : List String := #{members.to_json}
      def original : List Site := #{rows(original_sites)}
      def extracted : List Site := #{rows(alias_sites)}
      def actual : List Site := #{rows(actual_sites)}
      def mutant : List Site := #{rows(mutant)}
      example (key : String) (accepts : String → Prop) :
          permits original key accepts ↔
            permits extracted key (fun t => if t = name then ∃ m ∈ members, accepts m else accepts t) :=
        (preserves name members extracted original (by decide) key accepts).symm
      example (key : String) (accepts : String → Prop) :
          permits original key accepts ↔ permits actual key accepts := by
        have same : original = actual := by decide
        rw [same]
      example : check name members extracted mutant = false := by decide
      example : permits actual #{site.to_json} (· = #{sample.to_json}) ∧
          ¬ permits mutant #{site.to_json} (· = #{sample.to_json}) := by
        unfold permits
        decide +kernel
      def introduced : List Edit := #{lean_edits(introduced)}
      def removed : List Edit := #{lean_edits(removed)}
      def rest := #{text(rest)}
      def source := #{original_text(introduced, rest)}
      def intermediate := #{replaced_text(introduced, rest)}
      def output := #{replaced_text(removed, rest)}
      example : write introduced 0 (bytes source) = bytes intermediate := by
        have hs : source = render Edit.original rest introduced := by
          simp only [source, render, introduced, rest, #{LINES}]
        have ho : intermediate = render Edit.replacement rest introduced := by
          simp only [intermediate, render, introduced, rest, #{LINES}]
        rw [hs, ho]
        simpa using write_exact introduced "" rest
      example : write removed 0 (bytes intermediate) = bytes output := by
        have hs : intermediate = render Edit.original rest removed := by
          simp only [intermediate, render, removed, rest, #{LINES}]
        have ho : output = render Edit.replacement rest removed := by
          simp only [output, render, removed, rest, #{LINES}]
        rw [hs, ho]
        simpa using write_exact removed "" rest
      end Roundtrip
    LEAN
  end

  def rename_context(dir)
    project(dir)
    sig = dir.join("sig/inline_parser.rbs")
    code = dir.join("lib/inline_parser.rb")
    before, ruby = sig.read, code.read
    raise unless Digest::SHA256.hexdigest(before) == "91d919e68fd1032cd149a1fd9be40b53e4dac8fc9919e09fe9a3cbaa712a948b"
    members, original, diagnostics = snapshot(dir, CONTEXT)
    raise unless members == %w[::RBS::AST::Ruby::Declarations::ClassDecl ::RBS::AST::Ruby::Declarations::ModuleDecl]
    raise unless original.size == 6 && original.values.uniq == [[CONTEXT]]

    out = StringIO.new
    status = Tydy::CLI.new(out, $stderr).run(%W[rename-type #{CONTEXT} parser_context --root #{dir} --write])
    raise out.string unless status.zero? && JSON.parse(out.string.lines.last).dig("result", "verdict") == "written"
    after = sig.read
    body, actual, observed = snapshot(dir, RENAMED_CONTEXT)
    raise unless body == members && actual == original.transform_values { [RENAMED_CONTEXT] } && observed == diagnostics
    raise unless code.read == ruby && after == before.gsub(/\bmodule_context\b/, "parser_context")

    pieces = []
    rest = before
    while (match = rest.match(/\bmodule_context\b/))
      pieces << [match.pre_match, match[0], "parser_context"]
      rest = match.post_match
    end
    raise unless pieces.size == 7
    raise unless pieces.flat_map { |gap, original, _| [gap, original] }.join + rest == before
    raise unless pieces.flat_map { |gap, _, replacement| [gap, replacement] }.join + rest == after
    sig.write(after.sub("current_module!: () -> parser_context", "current_module!: () -> module_context"))
    dir.join("sig/sentinel.rbs").write("type module_context = Integer\n")
    _, broken, = snapshot(dir, RENAMED_CONTEXT)
    site = "current_module!.return"
    raise unless broken == actual.merge(site => ["::module_context"])
    expanded = original.transform_values { members }
    <<~LEAN
      namespace RenameContext
      def prior := #{CONTEXT.to_json}
      def renamed := #{RENAMED_CONTEXT.to_json}
      def members : List String := #{members.to_json}
      def before : List Site := #{rows(original)}
      def actual : List Site := #{rows(actual)}
      def expanded : List Site := #{rows(expanded)}
      def broken : List Site := #{rows(broken)}
      example (key : String) (accepts : String → Prop) :
          permits before key (fun t => if t = prior then ∃ m ∈ members, accepts m else accepts t)
            ↔ permits actual key (fun t => if t = renamed then ∃ m ∈ members, accepts m else accepts t) :=
        (preserves prior members before expanded (by decide) key accepts).trans
          (preserves renamed members actual expanded (by decide) key accepts).symm
      example : check renamed members broken expanded = false := by decide
      def edits : List Edit := #{lean_edits(pieces)}
      def rest := #{text(rest)}
      def source := #{original_text(pieces, rest)}
      def output := #{replaced_text(pieces, rest)}
      example : write edits 0 (bytes source) = bytes output := by
        have hs : source = render Edit.original rest edits := by simp only [source, render, edits, rest, #{LINES}]
        have ho : output = render Edit.replacement rest edits := by simp only [output, render, edits, rest, #{LINES}]
        rw [hs, ho]
        simpa using write_exact edits "" rest
      end RenameContext
    LEAN
  end
end

if $PROGRAM_NAME == __FILE__
  abort "usage: inline_parser.rb [--emit]" unless [[], ["--emit"]].include?(ARGV)
  proof = +"import AliasUnion\nimport SignatureBytes\nopen AliasUnion SignatureBytes\nset_option linter.unusedSimpArgs false\n"
  [InlineParser::CONTEXT, InlineParser::DIAGNOSTIC].each do |name|
    proof << Dir.mktmpdir { |dir| InlineParser.experiment(Pathname(dir), name) }
  end
  proof << Dir.mktmpdir { |dir| InlineParser.roundtrip(Pathname(dir)) }
  proof << Dir.mktmpdir { |dir| InlineParser.rename_context(Pathname(dir)) }
  DirectShop.replay(proof, true)
  puts ARGV.empty? ? "Checked InlineParser expansion, extraction and renaming, including six renamed references." : proof
end
