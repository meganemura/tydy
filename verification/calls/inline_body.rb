# frozen_string_literal: true

# One invocation from the defining file and one from another client.
# Only these generated shop fixtures are executed.
require_relative "../support/direct_shop"

#: (Hash[String, String] files) -> [Array[String], bool]
def observe(files)
  shop = Module.new
  %w[lib/tea.rb lib/ticket.rb].each { |path| shop.module_eval(files.fetch(path), path) }
  tea = shop::Tea.new
  values = [tea.sample, shop::Ticket.new.run(tea)]
  descriptors = values.map { |s| "⟨#{s.bytes}, #{s.encoding.name.inspect}, #{s.frozen?}⟩" }
  [descriptors, values.first.equal?(values.last)]
end

#: (Array[String] sites) -> String
def table(sites)
  "(fun site : Bool => if site then #{sites.first} else #{sites.last})"
end

#: (bool frozen, bool destination, ?binary: bool) -> String
def check(frozen, destination, binary: false)
  header = "# frozen_string_literal: #{destination}\n"
  header = "# encoding: binary\n#{header}" if binary
  literal = frozen ? '"Thé"' : '"Tea"'
  files = {
    "lib/tea.rb" => "# frozen_string_literal: #{frozen}\nclass Tea\n  def title\n    #{literal}\n  end\n  def sample\n    title\n  end\nend\n",
    "lib/ticket.rb" => "#{header}class Ticket\n  def run(tea)\n    tea.title\n  end\nend\n",
    "sig/tea.rbs" => "class Tea\n  def title: () -> String\n  def sample: () -> String\nend\nclass Ticket\n  def run: (Tea) -> String\nend\n"
  }
  expanded = {
    "lib/tea.rb" => files.fetch("lib/tea.rb").sub("  def title\n    #{literal}\n  end\n", "").sub("    title", "    #{literal}"),
    "lib/ticket.rb" => files.fetch("lib/ticket.rb").sub("tea.title", literal),
    "sig/tea.rbs" => files.fetch("sig/tea.rbs").sub("  def title: () -> String\n", "")
  }
  before, shared = observe(files)
  abort "unexpected starting identity" unless shared == frozen
  accept = frozen == destination && !binary
  Dir.mktmpdir("body") do |dir|
    %w[lib sig].each { Dir.mkdir(File.join(dir, _1)) }
    FileUtils.cp(File.join(__dir__, "../../test/fixtures/shop/Steepfile"), dir)
    files.each { |path, text| File.write(File.join(dir, path), text) }
    out = StringIO.new
    args = ["inline", "Tea#title", "--write", "--root", dir, "--checker", "steep"]
    status = Tydy::CLI.new(out, $stderr).run(args)
    result = JSON.parse(out.string.lines.last).fetch("result")
    actual = files.to_h { |path, _| [path, File.read(File.join(dir, path), encoding: "UTF-8")] }
    if accept
      abort out.string unless status.zero? && result.values_at("verdict", "proof") == %w[written checked]
      abort "unexpected inline" unless actual == expanded && observe(actual) == [before, shared]
    else
      abort out.string unless status == 1 && result["verdict"] == "refused" && result["calls"].zero?
      abort "refusal changed files" unless actual == files
    end
    after, = observe(accept ? actual : expanded)
    abort "missed destination difference" unless (before == after) == accept
    # The theorem quantifies over all sequences of these two callers.
    <<~LEAN
      example (next : Nat) : #{accept ? "" : "¬ "}(∀ calls,
          bodyTrace #{table(before)} calls next = bodyTrace #{table(after)} calls next) := by
        rw [body_iff]
        decide
    LEAN
  end
end

proofs = [check(false, false), check(true, true), check(true, false), check(false, true), check(false, false, binary: true)]
DirectShop.replay("import LiteralSharing\nopen LiteralSharing\n" + proofs.join, true)
puts "Proved two pairs of callers preserve string results. Refused three descriptor changes and replayed their counterexamples."
