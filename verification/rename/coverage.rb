# frozen_string_literal: true

require_relative "../support/paths"

require "json"
require "open3"
require "stringio"
require "tmpdir"
require_relative "../../lib/tydy"
require_relative "../support/literal_shop"
require_relative "../support/certificate"

# The closed shop has exactly one literal item.total in each Cart method.
# Enumerate sites and receivers from source without consulting trace results.
SOURCE = <<~RUBY.freeze #: String
  class Item
    def total
      100
    end
  end
  class Gift < Item
    def total
      0
    end
  end
  class Cart
    def bill(item)
      item.total
    end
    def quote(item)
      item.total
    end
  end
RUBY

SIGNATURE = <<~RBS.freeze #: String
  class Item
    def total: () -> Integer
  end
  class Gift < Item
    def total: () -> Integer
  end
  class Cart
    def bill: (Item) -> Integer
    def quote: (Item) -> Integer
  end
RBS

# Ruby and RBS both permit reopenings. Collapsing them into a hash can
# silently discard sites, so this extractor only accepts one declaration.
#: (Array[untyped] classes) { (untyped) -> Array[untyped] } -> void
def unique_classes!(classes, &definitions)
  names = classes.map { _1.name.to_s }
  raise ArgumentError, "reopened class" unless names.uniq.size == names.size
  classes.each do |node|
    methods = definitions.call(node).map(&:name)
    raise ArgumentError, "repeated method" unless methods.uniq.size == methods.size
  end
end

#: (Hash[String, String?] parents, Array[String] sites) -> Array[untyped]
def enumerate(parents, sites)
  paths = parents.keys.filter_map do |name|
    owners = []
    while name
      raise "cyclic hierarchy" if owners.include?(name)
      owners << name
      name = parents.fetch(name)
    end
    owners if owners.last == "Item"
  end
  sites.product(paths).map { |site, owners| { site:, owners: } }
end

#: (String source) -> Array[untyped]
def inventory(source)
  ast = Prism.parse(source)
  raise "invalid shop" unless ast.success?
  classes = ast.value.statements.body
  unique_classes!(classes) { _1.body&.body || [] }
  parents = classes.to_h { |node| [node.name.to_s, node.superclass&.name&.to_s] }
  sites = classes.find { _1.name == :Cart }.body.body.map do |method|
    body = method.body.body
    call = body.first
    raise "expected one item.total" unless body.one? && call.is_a?(Prism::CallNode) &&
                                         call.receiver.slice == "item" && call.name == :total
    "Cart##{method.name}"
  end
  enumerate(parents, sites)
end

#: (String signature) -> Array[untyped]
def declared(signature)
  classes = RBS::Parser.parse_signature(signature).last
  unique_classes!(classes) { _1.members }
  parents = classes.to_h { |node| [node.name.to_s, node.super_class&.name&.to_s] }
  sites = classes.find { _1.name.to_s == "Cart" }.members.map do |method|
    param = method.overloads.fetch(0).method_type.type.required_positionals.fetch(0)
    raise "unexpected receiver type" unless param.type.name.to_s == "Item"
    "Cart##{method.name}"
  end
  enumerate(parents, sites)
end

# Exercise concrete calls in both programs. The receiver is the first
# actual class in the chain. Each trace is independent of the inventories.
#: (String source) -> Hash[untyped, untyped]
def trace(source)
  shop = Module.new
  shop.module_eval(source)
  cart = shop::Cart.new
  classes = shop.constants(false).map { shop.const_get(_1) }.select { _1 <= shop::Item }
  classes.product(shop::Cart.public_instance_methods(false)).to_h do |klass, method|
    item = klass.new
    sends = []
    hook = TracePoint.new(:call) { |e| sends << e.method_id.to_s if e.self.equal?(item) }
    hook.enable { cart.public_send(method, item) }
    raise "expected one send" unless sends.size == 1
    tables = klass.ancestors.take_while { _1 != Object }.to_h do |owner|
      [owner.name.split("::").last, owner.public_instance_methods(false).map(&:to_s)]
    end
    [["Cart##{method}", tables.keys.first], [sends.first, tables]]
  end
end

#: (String original, String rewritten) -> Hash[Symbol, untyped]
def evidence(original, rewritten)
  [original, rewritten].each { Certificate.check_probes!(_1, "total", "price_total") }
  before = trace(original)
  after = trace(rewritten)
  raise "receiver set changed" unless before.keys.sort == after.keys.sort
  paths = before.map do |key, (sent, old)|
    actual, current = after.fetch(key)
    raise "ancestry changed" unless old.keys == current.keys
    chain = old.map { |owner, methods| { owner:, before: methods, after: current.fetch(owner) } }
    { site: key.first, sentBefore: sent, sentAfter: actual, chain: }
  end
  { oldName: "total", newName: "price_total", family: %w[Item Gift],
    inventory: inventory(original), rbs: declared(SIGNATURE), paths: }
end

[method(:inventory), method(:declared)].zip([SOURCE, SIGNATURE]).each do |extract, text|
  { "reopened class" => text + "class Cart\nend\n", "repeated method" => text.sub("quote", "bill") }.each do |reason, bad|
    extract.call(bad)
    abort "accepted #{reason} in #{extract.name}"
  rescue ArgumentError => error
    raise unless error.message == reason
  end
end

rewritten, rewritten_signature = Dir.mktmpdir("tydy-coverage") do |dir|
  Dir.mkdir("#{dir}/lib")
  Dir.mkdir("#{dir}/sig")
  File.write("#{dir}/lib/shop.rb", SOURCE)
  File.write("#{dir}/sig/shop.rbs", SIGNATURE)
  File.write("#{dir}/Steepfile", File.read(File.join(__dir__, "../../test/fixtures/shop/Steepfile")))
  out = StringIO.new
  args = ["rename", "Item#total", "price_total", "--write", "--root", dir, "--checker", "steep"]
  status = Tydy::CLI.new(out, $stderr).run(args)
  abort out.string unless status.zero? && JSON.parse(out.string.lines.last).dig("result", "verdict") == "written"
  [File.read("#{dir}/lib/shop.rb"), File.read("#{dir}/sig/shop.rbs")]
end

# All signatures in this fixture have fixed arity, parameter and return types.
# No other text change is part of this particular rename.
#: (String rewritten) -> bool
def signature_matches?(rewritten)
  rewritten == SIGNATURE.gsub("def total:", "def price_total:") && declared(rewritten) == declared(SIGNATURE)
end

abort "unexpected rewritten RBS" unless signature_matches?(rewritten_signature)
abort "accepted stale RBS" if signature_matches?(rewritten_signature.sub("price_total", "total"))
abort "accepted stale parameter" if signature_matches?(rewritten_signature.sub("(Item)", "(Gift)"))

LiteralShop.reject_unsupported(SOURCE)
changed = rewritten.sub("100", "0")
original_bodies = LiteralShop.bodies(SOURCE, :total)
written_bodies = LiteralShop.bodies(rewritten, :price_total)
changed_bodies = LiteralShop.bodies(changed, :price_total)
good = evidence(SOURCE, rewritten)
written = good.merge(beforeBodies: original_bodies, afterBodies: written_bodies)
certificate = Certificate.render(written, SOURCE, rewritten)
# Even if all the observed dispatch paths pass, an omitted probe must
# prevent replay of the certificate from either input.
%w[total price_total].each do |name|
  probe = "\ndefined?(Item.new.#{name})\n"
  [[SOURCE + probe, rewritten], [SOURCE, rewritten + probe]].each do |source, result|
    Certificate.render(written, source, result)
    abort "accepted an unreported availability check"
  rescue ArgumentError => error
    raise unless error.message == "observed method availability"
  end
end
if ARGV == ["--certificate"]
  print certificate
  exit
end
abort "stale Shop.lean" unless certificate == File.read(File.join(VerificationPaths::LEAN, "Shop.lean"))
changed_paths = evidence(SOURCE, changed)
expected_values = [100, 100, 0, 0]
abort "unexpected original result" unless LiteralShop.run(SOURCE) == expected_values
abort "rename changed a bill" unless LiteralShop.run(rewritten) == expected_values
abort "mutation did not change both Item results" unless LiteralShop.run(changed) == [0, 0, 0, 0]
extra = "class BonusGift < Gift\nend\n"
unknown = evidence(SOURCE + extra, rewritten + extra)
raise "unexpected inventory size" unless good[:inventory].size == 4 && unknown[:inventory].size == 6
paths = good.fetch(:paths)
gift = paths.find { _1[:chain].first[:owner] == "Gift" }
other = paths.find { _1[:site] == gift[:site] && _1 != gift }
rest = paths - [gift]
frame = gift[:chain].first
inconsistent = frame.merge(before: frame[:before] + ["label"], after: frame[:after] + ["label"])
wrong_tables = gift.merge(chain: [inconsistent, *gift[:chain].drop(1)])
# Each falsification starts with independently observed, passing paths.
tests = [
  ["complete", good.merge(paths: paths.reverse), []],
  ["changed-literal", changed_paths, []],
  ["ruby-only", unknown, ["rbs_coverage"]],
  ["omitted", good.merge(paths: rest), ["path_coverage"]],
  ["duplicate", good.merge(paths: rest + [other]), ["path_coverage"]],
  ["site", good.merge(paths: rest + [gift.merge(site: "Cart#missing")]), ["path_coverage"]],
  ["tables", good.merge(paths: rest + [wrong_tables]), ["tables"]],
  ["duplicate-inventory", good.merge(paths: paths * 2, inventory: good[:inventory] * 2, rbs: good[:rbs] * 2), ["inventory"]],
  ["truncated", good.merge(paths: rest + [gift.merge(chain: gift[:chain].take(1))]), ["path_coverage"]],
  ["bad-send", good.merge(paths: rest + [gift.merge(sentAfter: "total")]), %w[spelling edits]],
  ["empty", good.merge(inventory: [], rbs: [], paths: []), ["inventory"]]
]
# A path cannot override the batch's target family.
invalid = good.merge(id: "local-rename", paths: rest + [gift.merge(family: ["Gift"])])
input = JSON.generate(invalid) + "\n"
input << tests.map { |id, request, _| JSON.generate(request.merge(id:)) + "\n" }.join
bin = File.join(VerificationPaths::LEAN, ".lake/build/bin/rename-check")
out, err, status = Open3.capture3(bin, "--coverage", stdin_data: input)
abort err unless status.success?
want = tests.map { |id, _, failed| { id:, ok: failed.empty?, failed: } }
results = out.lines.map { JSON.parse(_1, symbolize_names: true) }
bad = results.shift
abort "expected a malformed path error" unless bad[:id] == "local-rename" && bad.key?(:error) && !bad.key?(:ok)
abort "unexpected coverage verdicts:\n#{out}" unless results == want
puts out

# Reuse exactly the paths checked above. Missing values on both sides must
# never provide a successful comparison.
mutation = changed_paths.merge(beforeBodies: original_bodies, afterBodies: changed_bodies)
abort "certificate missed changed price" if Certificate.render(mutation, SOURCE, changed) == certificate
checks = [
  ["written", written.merge(afterBodies: written_bodies.reverse), []],
  ["changed-literal", mutation, ["return"]],
  ["wrong-slot", written.merge(afterBodies: written_bodies.map { _1.merge(name: "total") }), %w[after_bodies return]],
  ["missing", written.merge(afterBodies: written_bodies.drop(1)), %w[after_bodies return]],
  ["missing-both", written.merge(beforeBodies: [], afterBodies: []), %w[before_bodies after_bodies return]],
  ["duplicate", written.merge(afterBodies: written_bodies * 2), ["after_bodies"]],
  ["omitted", written.merge(paths: rest), ["path_coverage"]]
]
malformed = written.merge(id: "string", afterBodies: written_bodies.map { _1.merge(value: _1[:value].to_s) })
input = JSON.generate(malformed) + "\n"
input << checks.map { |id, request, _| JSON.generate(request.merge(id:)) + "\n" }.join
out, err, status = Open3.capture3(bin, "--returns", stdin_data: input)
abort err unless status.success?
want = checks.map { |id, _, failed| { id:, ok: failed.empty?, failed: } }
results = out.lines.map { JSON.parse(_1, symbolize_names: true) }
bad = results.shift
abort "expected an integer error" unless bad[:id] == "string" && bad.key?(:error) && !bad.key?(:ok)
abort "unexpected return verdicts:\n#{out}" unless results == want
puts out

# Scan the wire format before any object parser can discard evidence.
record = JSON.generate(written.merge(id: "ambiguous"))
invalid = [
  record.sub('"value":100', '"value":0,"value":100'),
  record.sub('"value":100', '"value":100,"value":0'),
  record.sub('"value":100', '"val\\u0075e":0,"value":100'),
  record.sub('{', '{"inventory":[],')
]
raise "duplicate test missed the field" if invalid.include?(record)
out, err, status = Open3.capture3(bin, "--returns", stdin_data: (invalid + [record]).join("\n"))
abort err unless status.success?
errors = invalid.map { { id: "ambiguous", error: "duplicate JSON key" } }
expected = errors + [{ id: "ambiguous", ok: true, failed: [] }]
abort "ambiguous evidence accepted:\n#{out}" unless out.lines.map { JSON.parse(_1, symbolize_names: true) } == expected
