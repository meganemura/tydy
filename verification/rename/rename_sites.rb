# frozen_string_literal: true

# Compare the intended rename to the actual resolved signatures. Replacing
# only the class declarations reproduces both forms of silent capture.
require_relative "../signatures/import_sites"

module RenameSites
  module_function

  # Directives, spelling, replacement, original binding, declaration-only binding
  CASES = [
    ["use Lib::*", "Gone", "::Lib::New", "::Lib::Gone", "::Gone"],
    ["use Lib::Other as Gone\nuse Lib::*", "Gone", "::Lib::New", "::Lib::Gone", "::Lib::Other"],
    ["use Lib::*\nuse Lib::Other as Gone", "Gone", "Gone", "::Lib::Other", "::Lib::Other"],
    ["use Lib::Other as New\nuse Lib::*", "New", "::Lib::Other", "::Lib::Other", "::Lib::New"],
    ["use Lib::*\nuse Lib::Other as New", "New", "New", "::Lib::Other", "::Lib::Other"],
    ["use Lib::*\nuse Lib::Other as New", "Gone", "::Lib::New", "::Lib::Gone", "::Gone"],
    ["use Lib as L", "L::Gone", "::Lib::New", "::Lib::Gone", "::Lib::Gone"],
    ["use Lib::Gone as Saved", "Saved", "::Lib::New", "::Lib::Gone", "::Lib::Gone", "use ::Lib::New as Saved"],
    ["use Lib::Gone", "Gone", "::Lib::New", "::Lib::Gone", "::Lib::Gone", "use ::Lib::New as Gone"],
    ["use Lib::Gone, Lib::Other as Gone", "Gone", "Gone", "::Lib::Other", "::Lib::Other", "use ::Lib::New as Gone, Lib::Other as Gone"],
    ["use Lib::Gone::*", "::Gone", nil, "::Gone", "::Gone"]
  ].freeze

  def explicit_imports(source)
    _, dirs = RBS::Parser.parse_signature(source)
    dirs.flat_map(&:clauses).grep(RBS::AST::Directives::Use::SingleClause).map do |clause|
      "(#{(clause.new_name || clause.type_name.name).to_s.to_json}, #{clause.type_name.absolute!.to_s.to_json})"
    end.join(", ")
  end

  def experiment(dir, header, name, replacement, old, missed, after_header = header)
    %w[lib sig].each { dir.join(_1).mkdir }
    dir.join("Steepfile").write("target :lib do\n  signature 'sig'\n  check 'lib'\nend\n")
    body = "class Kept\n  def value = nil\n  def stable = nil\nend\n"
    consumer = "#{header}\nclass Kept\n  def value: () -> #{name}?\n  def stable: () -> ::Gone?\nend\n"
    items = ImportSites::ITEMS
    changed = items.sub("class Gone", "class New")
    ruby = dir.join("lib/items.rb")
    sig = dir.join("sig/items.rbs")
    uses = dir.join("sig/consumer.rbs")
    ruby.write(items + body)
    sig.write(items)
    uses.write(consumer)
    before = ImportSites.snapshot(dir, false, old)
    out = StringIO.new
    status = Tydy::CLI.new(out, $stderr).run(%W[class Lib::Gone New --write --root #{dir} --checker steep])
    result = JSON.parse(out.string.lines.last).fetch("result")
    if replacement
      raise out.string unless status.zero? && result["verdict"] == "written"
      raise unless ruby.read == changed + body && sig.read == changed
      raise unless uses.read == consumer.sub(header, after_header).sub("-> #{name}?", "-> #{replacement}?")
      after = ImportSites.snapshot(dir, false, old == "::Lib::Gone" ? "::Lib::New" : old)
      keys = [explicit_imports(consumer), explicit_imports(uses.read)] if header != after_header
    else
      raise out.string unless status == 1 && result["verdict"] == "refused"
      raise unless ruby.read == items + body && sig.read == items && uses.read == consumer
    end
    sig.write(changed)
    uses.write(consumer)
    [before, after, ImportSites.snapshot(dir, false, missed), keys]
  end

  def regenerate(dir)
    out, status = Open3.capture2e(Gem.ruby, Gem.bin_path("rbs-inline", "rbs-inline"),
      "--output=sig", "lib", chdir: dir.to_s)
    raise out unless status.success?
  end

  def inline_experiment(dir, header, written, old, outcome, stale)
    %w[lib sig].each { dir.join(_1).mkdir }
    dir.join("Steepfile").write("target :lib do\n  signature 'sig'\n  check 'lib'\nend\n")
    items = dir.join("lib/items.rb")
    consumer = dir.join("lib/consumer.rb")
    items.write("# rbs_inline: enabled\n" + ImportSites::ITEMS)
    consumer.write(<<~RUBY)
      # rbs_inline: enabled
      #{header}
      class Kept
        # @rbs return: #{written}?
        def value = nil
        # @rbs return: ::Gone?
        def stable = nil
      end
    RUBY
    original_source = consumer.read
    regenerate(dir)
    before = ImportSites.snapshot(dir, false, old)
    out = StringIO.new
    status = Tydy::CLI.new(out, $stderr).run(%W[class Lib::Gone New --write --root #{dir} --checker steep])
    raise out.string unless status.zero? && JSON.parse(out.string.lines.last).dig("result", "verdict") == "written"
    edited = ImportSites.snapshot(dir, false, outcome)
    regenerate(dir)
    regenerated = ImportSites.snapshot(dir, false, outcome)
    consumer.write(original_source)
    regenerate(dir)
    [before, edited, regenerated, ImportSites.snapshot(dir, false, stale)]
  end

  def run
    proof = +<<~LEAN
      import RenameSites
      open ImportSites
      def change (s : String) := if s = "::Lib::Gone" then "::Lib::New" else s
    LEAN
    CASES.each_with_index do |args, i|
      before, after, missed, keys = Dir.mktmpdir { |tmp| experiment(Pathname(tmp), *args) }
      expected = args[3] == "::Lib::Gone" ? "::Lib::New" : args[3]
      proof << <<~LEAN
        namespace Case#{i}
        def original : Snapshot := #{before}
        def declarationsOnly : Snapshot := #{missed}
        example : renamed change original declarationsOnly = #{expected == args[4] && !keys} := by decide
      LEAN
      if after
        proof << <<~LEAN
          def actual : Snapshot := #{after}
          theorem checked : renamed change original actual = true := by decide
          theorem fresh (site : String) :
              (site, "::Lib::New") ∈ actual.sites ↔ (site, "::Lib::Gone") ∈ original.sites :=
            no_capture original actual "::Lib::Gone" "::Lib::New" (by decide) checked site
        LEAN
      end
      if keys
        proof << <<~LEAN
          def oldImports : List (String × String) := [#{keys[0]}]
          def newImports : List (String × String) := [#{keys[1]}]
          theorem binding (spelling : String) :
              selected newImports spelling = (selected oldImports spelling).map change :=
            (congrArg (fun imports => selected imports spelling)
              (show newImports = retarget change oldImports from by decide)).trans
              (selected_retarget change oldImports spelling)
        LEAN
      end
      proof << "end Case#{i}\n"
    end
    [
      ["# @rbs use Lib as L,\n#   Lib::*", "Gone", "::Lib::Gone", "::Lib::New", "::Gone"],
      ["# @rbs use Lib as L", "L::Gone", "::Lib::Gone", "::Lib::New", "::Lib::Gone"],
      ["# @rbs use Lib::*\n# @rbs use Lib::Other as Gone", "Gone", "::Lib::Other", "::Lib::Other", "::Lib::Other"],
      ["# @rbs use Lib as L,\n#   Lib::Gone as Saved", "Saved", "::Lib::Gone", "::Lib::New", "::Lib::Gone"],
      ["# @rbs use Lib::Gone", "Gone", "::Lib::Gone", "::Lib::New", "::Lib::Gone"]
    ].each_with_index do |args, i|
      before, edited, regenerated, stale = Dir.mktmpdir { |tmp| inline_experiment(Pathname(tmp), *args) }
      proof << <<~LEAN
        namespace Inline#{i}
        def original : Snapshot := #{before}
        def edited : Snapshot := #{edited}
        def regenerated : Snapshot := #{regenerated}
        def stale : Snapshot := #{stale}
        theorem checked : renamed change original regenerated = true := by decide
        example : check edited regenerated = true := by decide
        example : renamed change original stale = #{args[3] == args[4]} := by decide
        end Inline#{i}
      LEAN
    end
    DirectShop.replay(proof, true)
    proof
  end
end

abort "usage: rename_sites.rb [--emit]" unless [[], ["--emit"]].include?(ARGV)
proof = RenameSites.run
puts ARGV.empty? ? "Checked ten class renames, one refusal, eleven declaration-only controls and five regenerated signatures." : proof
