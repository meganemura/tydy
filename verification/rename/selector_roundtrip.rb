# frozen_string_literal: true

require_relative "cli_selector"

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
  invoke("verify", [*files, proof], 0)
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
  contrast_rename(root, pair, inputs)
  unless ARGV.empty?
    Dir.mkdir(ARGV.first)
    FileUtils.cp(dir.children, ARGV.first)
  end
end
puts "Replayed extraction and inlining. Rejected seven stale or unsupported inputs. Strict rename blocked. Normal rename lost the diff handler."
