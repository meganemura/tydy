# frozen_string_literal: true

require_relative "../support/paths"

require "fileutils"
require "json"
require "open3"
require "stringio"
require "tmpdir"
require_relative "../../lib/tydy"
require_relative "../support/certificate"

# Use the fixture's own calls and Ruby classes, independently of the call
# declarations and family reported by the checker under test.
#: (String source, String path) -> Hash[String, untyped]
def observe(source, path)
  Certificate.check_probes!(source, "total", "price_total")
  shop = Module.new
  shop.module_eval(source, path, 1)
  cart = shop::Cart.new([shop::Item.new(50), shop::Gift.new(50)])
  classes = [shop::Item, shop::Gift, shop::Box]
  names = classes.to_h { |klass| [klass, klass.name.split("::").last] }
  calls = []
  trace = TracePoint.new(:call) do |event|
    receiver = event.self.class
    calls << [receiver, event.method_id.to_s] if names.key?(receiver)
  end
  trace.enable do
    cart.sum
    cart.box_total
  end

  raise "expected one call on each receiver" unless calls.map(&:first) == classes

  calls.to_h do |klass, sent|
    ancestors = klass.ancestors.take_while { _1 != Object }
    methods = ancestors.to_h { |owner| [names.fetch(owner), owner.public_instance_methods(false).map(&:to_s)] }
    [names.fetch(klass), [sent, methods]]
  end
end

#: (Hash[String, untyped] before, Hash[String, untyped] after, String label) -> Array[untyped]
def cases(before, after, label)
  before.map do |receiver, (sent_before, old_methods)|
    sent_after, new_methods = after.fetch(receiver)
    raise "class path changed" unless old_methods.keys == new_methods.keys

    chain = old_methods.map { |owner, methods| { owner:, before: methods, after: new_methods.fetch(owner) } }
    { id: "#{label}/#{receiver}", oldName: "total", newName: "price_total", family: %w[Item Gift],
      sentBefore: sent_before, sentAfter: sent_after, chain: }
  end
end

Dir.mktmpdir("tydy-shop") do |dir|
  FileUtils.cp_r(File.join(__dir__, "../../test/fixtures/shop/."), dir)
  path = File.join(dir, "lib/shop.rb")
  before = observe(File.read(path), path)

  out = StringIO.new
  status = Tydy::CLI.new(out, $stderr).run(["rename", "Item#total", "price_total", "--write",
                                          "--root", dir, "--checker", "steep"])
  abort out.string unless status.zero? && JSON.parse(out.string.lines.last).dig("result", "verdict") == "written"
  source = File.read(path)
  requests = cases(before, observe(source, path), "written")

  # Miss one override. The call still succeeds because it finds Item's method.
  mutant = source.sub("class Gift < Item\n  def price_total", "class Gift < Item\n  def total")
  requests.concat(cases(before, observe(mutant, path), "mutant"))

  # An extra public definition changes no observed call. Dispatch alone
  # therefore accepts the edit even though the table is wrong.
  extra = source + "\nclass Gift\n  def discount\n    0\n  end\nend\n"
  requests.concat(cases(before, observe(extra, path), "extra"))
  input = requests.map { JSON.generate(_1) + "\n" }.join
  bin = File.join(VerificationPaths::LEAN, ".lake/build/bin/rename-check")
  [[], ["--edits"]].each do |args|
    result, error, process = Open3.capture3(bin, *args, stdin_data: input)
    abort error unless process.success?
    expected = requests.map do |r|
      failed = []
      failed << "owner" if r[:id] == "mutant/Gift"
      failed << "table_edits" if !args.empty? && %w[mutant/Gift extra/Gift].include?(r[:id])
      { "id" => r[:id], "ok" => failed.empty?, "failed" => failed }
    end
    abort "unexpected verdicts:\n#{result}" unless result.lines.map { JSON.parse(_1) } == expected

    puts args.empty? ? "Dispatch" : "Dispatch and edits"
    puts result
  end
end
