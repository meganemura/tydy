# frozen_string_literal: true

require_relative "../support/paths"

# Run the real rename at a call typed as Item. A subclass that inherits
# total can still intercept price_total even if Steep sees the same owner.
require "fileutils"
require "json"
require "open3"
require "stringio"
require "tmpdir"
require_relative "../../lib/tydy"
require_relative "../support/certificate"

CLASSES = %w[Item Gift BoxedGift].freeze #: Array[String]

#: (Array[String] family, String? collision) -> Hash[String, String]
def project(family, collision)
  source = +""
  sig = +""
  CLASSES.each_with_index do |name, i|
    header = i.zero? ? "class #{name}\n" : "class #{name} < #{CLASSES[i - 1]}\n"
    source << header
    sig << header
    methods = []
    methods << "total" if family.include?(name)
    methods << "price_total" if name == collision
    methods.each do |method|
      source << "  def #{method}\n    #{name.inspect}\n  end\n"
      sig << "  def #{method}: () -> String\n"
    end
    source << "end\n"
    sig << "end\n"
  end
  source << "class Cart\n  def bill(item)\n    item.total\n  end\nend\n"
  sig << "class Cart\n  def bill: (Item) -> String\nend\n"
  { "Steepfile" => File.read(File.join(__dir__, "../../test/fixtures/shop/Steepfile")),
    "lib/shop.rb" => source, "sig/shop.rbs" => sig }
end

#: (String dir) -> Hash[String, String]
def files(dir)
  Dir.glob("**/*", base: dir, flags: File::FNM_DOTMATCH).select { File.file?(File.join(dir, _1)) }
     .to_h { |path| [path, File.binread(File.join(dir, path))] }
end

# Each body returns its owner's label. Keep the observed result separate
# from the method tables supplied to Lean.
#: (String source) -> Hash[String, untyped]
def observations(source)
  Certificate.check_probes!(source, "total", "price_total")
  shop = Module.new
  shop.module_eval(source)
  cart = shop::Cart.new
  names = CLASSES.to_h { |name| [shop.const_get(name, false), name] }
  names.to_h do |klass, receiver|
    item = klass.new
    sends = []
    trace = TracePoint.new(:call) do |event|
      sends << [event.method_id.to_s, names.fetch(event.defined_class)] if event.self.equal?(item)
    end
    result = trace.enable { cart.bill(item) }
    raise "expected one call on #{receiver}" unless sends.size == 1
    sent, owner = sends.first
    raise "#{receiver}: #{owner} returned #{result.inspect}" unless result == owner
    path = klass.ancestors.take_while { _1 != Object }
    methods = path.to_h { |k| [names.fetch(k), k.public_instance_methods(false).map(&:to_s)] }
    [receiver, [sent, owner, methods]]
  end
end

#: (String id, Array[String] family, String source, String rewritten) -> void
def check_dispatch(id, family, source, rewritten)
  before = observations(source)
  after = observations(rewritten)
  expected = []
  requests = before.map do |receiver, (sent, owner, old_methods)|
    actual, new_owner, new_methods = after.fetch(receiver)
    raise "#{id}: class path changed" unless old_methods.keys == new_methods.keys
    chain = old_methods.map { |name, methods| { owner: name, before: methods, after: new_methods.fetch(name) } }
    label = "#{id}/#{receiver}"
    failed = []
    failed << "name" unless actual == "price_total"
    failed << "owner" unless owner == new_owner
    expected << { id: label, ok: failed.empty?, failed: }
    warn "#{label}: CRuby dispatched to #{owner} -> #{new_owner}" unless owner == new_owner
    { id: label, oldName: "total", newName: "price_total", family:, sentBefore: sent, sentAfter: actual, chain: }
  end
  input = requests.map { JSON.generate(_1) + "\n" }.join
  result, err, process = Open3.capture3(File.join(VerificationPaths::LEAN, ".lake/build/bin/rename-check"), stdin_data: input)
  abort err unless process.success?
  actual = result.lines.map { JSON.parse(_1, symbolize_names: true) }
  raise "#{id}: Lean and CRuby disagree. Expected #{expected.inspect}, got #{actual.inspect}" unless expected == actual
  raise "#{id}: unsafe rename\n#{result}" unless actual.all? { _1.fetch(:ok) }
end

#: (Array[String] family, String? collision) -> void
def check_rename(family, collision)
  id = "family=#{family.join(",")},collision=#{collision || "none"}"
  Dir.mktmpdir("tydy-hierarchy") do |dir|
    original = project(family, collision)
    original.each do |path, source|
      file = File.join(dir, path)
      FileUtils.mkdir_p(File.dirname(file))
      File.write(file, source)
    end
    out = StringIO.new
    status = Tydy::CLI.new(out, $stderr).run(["rename", "Item#total", "price_total", "--write",
                                            "--root", dir, "--checker", "steep"])
    lines = out.string.lines.map { JSON.parse(_1) }
    verdict = lines.last.dig("result", "verdict")
    current = files(dir)
    if status == 1 && verdict == "refused"
      raise "#{id}: refusal changed files" unless current == original
      reasons = lines.filter_map { _1.dig("blocker", "reason") }
      raise "#{id}: unexpected refusal\n#{out.string}" unless collision && reasons.any? { _1.include?("price_total") }
    else
      raise "#{id}: unexpected result\n#{out.string}" unless status.zero? && verdict == "written"
      check_dispatch(id, family, original.fetch("lib/shop.rb"), current.fetch("lib/shop.rb"))
      raise "#{id}: accepted a collision" if collision
      expected = original.transform_values { _1.gsub(/\btotal\b/, "price_total") }
      raise "#{id}: incorrect Ruby or RBS edits" unless current == expected
    end
  end
end

failures = []
[false, true].repeated_permutation(CLASSES.size - 1) do |overrides|
  family = CLASSES.zip([true, *overrides]).filter_map { |name, defines| name if defines }
  [nil, *CLASSES].each do |collision|
    check_rename(family, collision)
  rescue RuntimeError => e
    failures << e.message
  end
end
abort failures.join("\n") unless failures.empty?
puts "4 written renames preserved 12 dispatches. 12 collisions were refused without changing files."
