# frozen_string_literal: true

require_relative "cli_selector"
require_relative "cli_prefix"

DRIVER = "lib/rbs/cli/diff.rb"
SIG = "sig/cli/diff.rbs"
SITE = "#{DRIVER}:57"

#: (Pathname root, Array[String] args, String verdict, String? proof) -> Array[untyped]
def apply_edit(root, args, verdict, proof)
  io = StringIO.new
  status = Tydy::CLI.new(io, $stderr).run([*args, "--root", root.to_s, "--checker", "steep", "--write"])
  rows = io.string.lines.map { JSON.parse(_1) }
  result = rows.pop.fetch("result")
  abort io.string unless status == (proof ? 0 : 1) && result.values_at("verdict", "proof", "edits") == [verdict, proof, 2]
  rows
end

#: (String mode, Array[Pathname] files, Integer status) -> String
def invoke(mode, files, status)
  cmd = File.join(__dir__, "cli_selector.rb")
  out, err, exit_status = Open3.capture3(RbConfig.ruby, cmd, mode, *files.map(&:to_s))
  abort "unexpected #{mode} result #{exit_status}: #{err}" unless exit_status.exitstatus == status
  if status.zero?
    return out if mode == "issue"
    result = JSON.parse(out)
    abort out unless result["status"] == "verified" && result["sha256"] == Digest::SHA256.file(files.last).hexdigest
  else
    abort err unless JSON.parse(err)["status"] == (status == 1 ? "mismatch" : "unsupported")
  end
  out
end

#: (Pathname dir, Array[Pathname] files, String name) -> Pathname
def prove(dir, files, name)
  proof = dir.join("#{name}.lean")
  proof.binwrite(invoke("issue", files, 0))
  result = JSON.parse(invoke("verify", [*files, proof], 0))
  if name.start_with?("Constructor")
    require_shape(result["scope"] == "rbs_diff_constructor" && result.fetch("assumptions").size == 2)
  else
    require_shape(result["scope"] == "rbs_diff_selector")
  end
  proof
end

#: (Pathname dir, Array[Pathname] before, Array[Pathname] after) -> void
def check_files(dir, before, after)
  extract = prove(dir, before + after, "Extract")
  inline = prove(dir, after + before, "Inline")
  invoke("verify", [*before, *after, inline], 1)
  tampered = dir.join("tampered")
  tampered.binwrite(extract.binread + "\n-- unexpected Lean data\n")
  invoke("verify", [*before, *after, tampered], 1)
  code, sig = after
  [
    [code.binread.sub("handler =", "chosen_key =").sub("(handler,", "(chosen_key,"), 1],
    [code.binread.sub(CliSelector::LITERAL, '"run_diff"'), 2],
    [code.binread.sub("(handler,", "(format,"), 2],
    [code.binread + "\n", 2]
  ].each do |text, status|
    tampered.binwrite(text)
    invoke("verify", [*before, tampered, sig, extract], status)
  end
  tampered.binwrite(sig.binread + "\n")
  invoke("verify", [*before, code, tampered, extract], 2)
  tampered.delete
end

#: (Pathname dir, Array[Pathname] before, Array[Pathname] after) -> void
def check_constructor(dir, before, after)
  extract = prove(dir, before + after, "ConstructorExtract")
  prove(dir, after + before, "ConstructorInline")
  invoke("verify", [*before, *after, dir.join("Extract.lean")], 1)
  code, sig = after
  tampered = dir.join("tampered")
  %w[type_name after_path].each do |name|
    tampered.binwrite(code.binread.sub("type_name: absolute_name", "type_name: #{name}"))
    invoke("verify", [*before, tampered, sig, extract], 2)
  end
  tampered.delete
end

# Check the evidence reader out of process. Only a validated pair of
# proofs may report a counterexample. Early failure gives one result.
def check_report(files, code, *statuses)
  reader = File.join(__dir__, "verify_prefix.rb")
  out, err, status = Open3.capture3(RbConfig.ruby, reader, *files.map(&:to_s))
  rows = out.lines.map { JSON.parse(_1) }
  scopes = %w[rbs_diff_constructor rbs_diff_observations].take(statuses.size)
  unless status.exitstatus == code && rows.map { _1["scope"] } == scopes && rows.map { _1["status"] } == statuses
    abort "unexpected observation replay: #{out} #{err}"
  end
  if code == 3
    require_shape(rows.last.values_at("condition", "setup", "before", "after") ==
                  %w[stable_receiver prepended original replacement])
  end
end

def check_observations(dir, before, after)
  original = before.first.binread
  edited = after.first.binread
  CliPrefix.record(dir, original, edited)
  proof = dir.join("ConstructorExtract.lean")
  recording = dir.join("Prefix.json")
  runs = dir.join("Prefix.lean")
  inputs = [*before, *after, proof]
  check_report([*inputs, recording, runs], 3, "verified", "counterexample")
  check_report([*before, *after, runs, recording, proof], 1, "mismatch")
  check_report([*after, *before, dir.join("ConstructorInline.lean"), recording, runs], 1, "verified", "mismatch")
  check_report([*inputs, recording, proof], 1, "verified", "mismatch")
  check_report([*inputs, dir.join("missing.json"), runs], 2, "verified", "unsupported")

  # Even a matching regeneration from internally contradictory facts
  # must fail Lean checking. Stale hashes alone cannot catch this.
  samples = JSON.parse(recording.binread).fetch("runs")
  samples.fetch("prepended").last[4] = true
  source = proof.binread
  raw = PrefixEvidence.record(original, edited, source, samples)
  tampered = dir.join("tampered.json")
  tampered.binwrite(raw)
  bad = dir.join("tampered.lean")
  bad.binwrite(PrefixEvidence.render(source, raw, samples))
  check_report([*inputs, tampered, bad], 1, "verified", "proof_failed")
  tampered.binwrite(recording.binread.sub("{", '{"before":"duplicate",'))
  check_report([*inputs, tampered, runs], 2, "verified", "unsupported")
  tampered.delete
  bad.delete
end

# Small independent CRuby controls. No code from the supplied files runs.
module ConstructorProbe
  EVENTS = []

  class Original
    def self.new(type_name:)
      [self, type_name]
    end
  end

  class Changed < Original
  end

  def self.compute(action)
    EVENTS << :compute
    case action
    when :raise then raise ArgumentError
    when :replace
      remove_const(:Diff)
      const_set(:Diff, Changed)
    end
    :parsed
  end

  def self.observe(extracted, action, path = nil)
    EVENTS.clear
    path ? autoload(:Diff, path) : const_set(:Diff, Original)
    if extracted
      absolute_name = compute(action)
      ConstructorProbe::Diff.new(type_name: absolute_name)
    else
      ConstructorProbe::Diff.new(type_name: compute(action))
    end
  rescue ArgumentError
    :raised
  ensure
    remove_const(:Diff) if const_defined?(:Diff, false)
  end
end

def check_lookup
  probe = ConstructorProbe
  both = [false, true]
  require_shape(both.map { probe.observe(_1, :same) } == [[probe::Original, :parsed]] * 2)
  require_shape(both.map { probe.observe(_1, :raise) } == [:raised, :raised])
  require_shape(both.map { probe.observe(_1, :replace).first } == [probe::Original, probe::Changed])
  Dir.mktmpdir("autoload") do |dir|
    traces = both.map do |saved|
      path = File.join(dir, "diff_#{saved}.rb")
      File.write(path, "ConstructorProbe::EVENTS << :autoload\nConstructorProbe::Diff = ConstructorProbe::Original\n")
      require_shape(probe.observe(saved, :raise, path) == :raised)
      probe::EVENTS.dup
    end
    require_shape(traces == [[:autoload, :compute], [:compute]])
  end
end

# A dynamic assumption is observable in the normal rename. Compare the
# actual edited Ruby and RBS inventory with the original route in Lean.
#: (Pathname root, Array[Pathname] pair, Array[untyped] inputs) -> void
def contrast_rename(root, pair, inputs)
  args = %w[rename RBS::CLI::Diff#run_diff render_diff]
  reason = "public_send names a method at run time"
  original = pair.map(&:binread)
  strict = apply_edit(root, [*args, "--strict"], "refused", nil)
  require_shape(strict.any? { _1.dig("blocker", "reason") == reason })
  require_shape(pair.map(&:binread) == original)
  normal = apply_edit(root, args, "written", "proven")
  require_shape(normal.any? { _1.dig("assumption", "reason") == reason })
  changed = route(inputs.first, pair.first.read, *diff_contract(root))
  DirectShop.replay(diff_proof(*inputs) + <<~LEAN, true)
    def renamed : Route := #{changed}
    example : checkRoute cli renamed = false := by decide
    example : (candidates route "diff").isEmpty = false := by decide
    example : (candidates renamed "diff").isEmpty = true := by decide
    example : (candidates renamed "markdown").isEmpty = false := by decide
  LEAN
end

abort "usage: selector_roundtrip.rb [NEW_DIRECTORY]" unless ARGV.empty? || (ARGV.one? && !File.exist?(ARGV.first))
source, *inputs = diff_files
Dir.mktmpdir("selector") do |tmp|
  root = Pathname(tmp).join("project")
  dir = Pathname(tmp).join("evidence")
  dir.mkdir
  [DRIVER, SIG, "sig/cli.rbs", "sig/diff.rbs"].each do |path|
    root.join(path).dirname.mkpath
    FileUtils.cp(source.join(path), root.join(path))
  end
  FileUtils.cp(File.expand_path("../../test/fixtures/shop/Steepfile", __dir__), root)
  pair = [root.join(DRIVER), root.join(SIG)]
  snapshot = lambda do |name|
    pair.map do |path|
      saved = dir.join("#{name}#{path.extname}")
      FileUtils.cp(path, saved)
      saved
    end
  end
  before = snapshot.call("Before")
  apply_edit(root, ["extract-local", SITE, CliSelector::LITERAL, "handler"], "written", "checked")
  after = snapshot.call("After")
  apply_edit(root, ["inline-local", SITE], "written", "checked")
  require_shape(pair.map(&:binread) == before.map(&:binread))
  check_files(dir, before, after)
  apply_edit(root, ["extract-local", "#{DRIVER}:50", CliSelector::COMPUTE, "absolute_name"], "written", "checked")
  constructor = snapshot.call("Constructor")
  apply_edit(root, ["inline-local", "#{DRIVER}:49"], "written", "checked")
  require_shape(pair.map(&:binread) == before.map(&:binread))
  check_constructor(dir, before, constructor)
  check_observations(dir, before, constructor)
  check_lookup
  contrast_rename(root, pair, inputs)
  unless ARGV.empty?
    Dir.mkdir(ARGV.first)
    FileUtils.cp(dir.children, ARGV.first)
  end
end
puts "Separated a verified conditional edit from a recorded counterexample. Rejected six invalid reports."
puts "Compared six driver runs. The prepended prefix check changed the constructor receiver."
puts "Replayed both round trips. Rejected ten stale or unsupported inputs. Observed class replacement and autoload. Strict rename blocked. Normal rename lost the diff handler."
