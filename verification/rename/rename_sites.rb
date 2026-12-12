# frozen_string_literal: true

# Compare the intended rename to the actual resolved signatures. Replacing
# only the class declarations reproduces both forms of silent capture.
require_relative "import_sites"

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
    ["use Lib::Gone as Saved", "Saved", nil, "::Lib::Gone", "::Lib::Gone"]
  ].freeze

  def experiment(dir, header, name, replacement, old, missed)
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
      raise unless uses.read == consumer.sub("-> #{name}?", "-> #{replacement}?")
      after = ImportSites.snapshot(dir, false, old == "::Lib::Gone" ? "::Lib::New" : old)
    else
      raise out.string unless status == 1 && result["verdict"] == "refused"
      raise unless ruby.read == items + body && sig.read == items && uses.read == consumer
    end
    sig.write(changed)
    uses.write(consumer)
    [before, after, ImportSites.snapshot(dir, false, missed)]
  end

  def run
    proof = +<<~LEAN
      import RenameSites
      open ImportSites
      def change (s : String) := if s = "::Lib::Gone" then "::Lib::New" else s
    LEAN
    CASES.each_with_index do |args, i|
      before, after, missed = Dir.mktmpdir { |tmp| experiment(Pathname(tmp), *args) }
      proof << <<~LEAN
        namespace Case#{i}
        def original : Snapshot := #{before}
        def declarationsOnly : Snapshot := #{missed}
        example : renamed change original declarationsOnly = #{args[1] == args[2]} := by decide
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
      proof << "end Case#{i}\n"
    end
    DirectShop.replay(proof, true)
    proof
  end
end

abort "usage: rename_sites.rb [--emit]" unless [[], ["--emit"]].include?(ARGV)
proof = RenameSites.run
puts ARGV.empty? ? "Checked seven class renames, one refusal and eight declaration-only controls." : proof
