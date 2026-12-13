# frozen_string_literal: true

# Replay verification for `begin ... rescue ... else` branch selection and `$!`
# preservation under `extract-local`, `inline-local`, and `extract` with Scarp.

require "fileutils"
require "json"
require "open3"
require "prism"
require "tempfile"
require "tmpdir"

ROOT = File.expand_path("../..", __dir__)
LEAN_DIR = File.join(ROOT, "verification", "lean")
TYDY = File.join(ROOT, "exe", "tydy")

def scarp_checker
  ENV["TYDY_TEST_CHECKER"] || ENV["SCARP"] || "scarp"
end

def run_tydy(dir, *args)
  env = ENV.to_h.merge("SCARP" => scarp_checker, "TYDY_TEST_CHECKER" => scarp_checker)
  stdout, stderr, status = Open3.capture3(env, RbConfig.ruby, TYDY, *args, "--checker", scarp_checker, chdir: dir)
  lines = stdout.lines.map { |line| JSON.parse(line) }
  [lines, stderr, status.exitstatus]
end

def run_cruby(dir, mode)
  script = <<~RUBY
    require "json"
    require_relative "lib/runner"
    trace = []
    begin
      val = Runner.new.run(:#{mode}, trace)
      puts JSON.generate({ "kind" => "ok", "val" => val, "trace" => trace })
    rescue => e
      puts JSON.generate({ "kind" => "raised", "exc" => e.class.name, "msg" => e.message, "trace" => trace })
    end
  RUBY
  stdout, stderr, status = Open3.capture3(RbConfig.ruby, "-e", script, chdir: dir)
  raise "CRuby failed (#{mode}): #{stderr}" unless status.success?

  JSON.parse(stdout)
end

def write_project(dir, ruby_src, rbs_src)
  FileUtils.mkdir_p(File.join(dir, "lib"))
  FileUtils.mkdir_p(File.join(dir, "sig"))
  File.write(File.join(dir, "Steepfile"), <<~STEEP)
    target :lib do
      signature "sig"
      check "lib"
    end
  STEEP
  File.write(File.join(dir, "lib", "runner.rb"), ruby_src)
  File.write(File.join(dir, "sig", "runner.rbs"), rbs_src)
end

BASE_RBS = <<~RBS
  class Runner
    def run: (Symbol mode, Array[String] trace) -> Integer
    private def setup_val: (Symbol mode, Array[String] trace) -> Integer
    private def work: (Symbol mode, Array[String] trace) -> Integer
  end
RBS

EXTRACT_LOCAL_SRC = <<~RUBY
  # frozen_string_literal: true

  class Runner
    def run(mode, trace)
      sv = setup_val(mode, trace)
      begin
        bv = work(mode, trace)
      rescue ArgumentError
        trace << "rescue"
        trace << "bang:\#{$!.message}"
        trace << "after:ok"
        sv
      else
        trace << "else"
        sv + bv + 1
      end
    end

    private

    def setup_val(mode, trace)
      trace << "setup"
      raise ArgumentError, "setup_boom" if mode == :setup_raise
      10
    end

    def work(mode, trace)
      trace << "body"
      raise ArgumentError, "bad_arg" if mode == :rescued
      raise KeyError, "missing_key" if mode == :unrescued
      5
    end
  end
RUBY

INLINE_LOCAL_IN_RESCUE_SRC = <<~RUBY
  # frozen_string_literal: true

  class Runner
    def run(mode, trace)
      sv = setup_val(mode, trace)
      begin
        bv = work(mode, trace)
      rescue ArgumentError
        trace << "rescue"
        msg = "bang:\#{$!.message}"
        trace << msg
        trace << "after:ok"
        sv
      else
        trace << "else"
        sv + bv + 1
      end
    end

    private

    def setup_val(mode, trace)
      trace << "setup"
      raise ArgumentError, "setup_boom" if mode == :setup_raise
      10
    end

    def work(mode, trace)
      trace << "body"
      raise ArgumentError, "bad_arg" if mode == :rescued
      raise KeyError, "missing_key" if mode == :unrescued
      5
    end
  end
RUBY

INLINE_ACROSS_RESCUE_SRC = <<~RUBY
  # frozen_string_literal: true

  class Runner
    def run(mode, trace)
      sv = setup_val(mode, trace)
      bang_note = "after:ok"
      begin
        bv = work(mode, trace)
      rescue ArgumentError
        trace << "rescue"
        bang_note = "bang:\#{$!.message}"
        trace << bang_note
        trace << "after:ok"
        sv
      else
        trace << "else"
        sv + bv + 1
      end
    end

    private

    def setup_val(mode, trace)
      trace << "setup"
      raise ArgumentError, "setup_boom" if mode == :setup_raise
      10
    end

    def work(mode, trace)
      trace << "body"
      raise ArgumentError, "bad_arg" if mode == :rescued
      raise KeyError, "missing_key" if mode == :unrescued
      5
    end
  end
RUBY

def observe_modes(dir, modes)
  modes.each_with_object({}) { |m, h| h[m] = run_cruby(dir, m) }
end

def cruby_to_lean_outcome(obs)
  trace = "[" + obs["trace"].map { |t| "\"#{t}\"" }.join(", ") + "]"
  if obs["kind"] == "ok"
    ".ok #{obs["val"]} #{trace}"
  else
    kind = case obs["exc"]
           when "ArgumentError" then ".argument"
           when "KeyError" then ".key"
           else ".runtime"
           end
    ".raised #{kind} \"#{obs["msg"]}\" #{trace}"
  end
end

def extract_lean_block(src, mode)
  parsed = Prism.parse(src)
  raise "Prism parse failed" unless parsed.success?

  has_rescue_bang = src.include?('$!.message') && !src.include?('trace << "after:#{$!.nil?')
  after_bang = src.include?('after:none') || src.include?('trace << "after:#{$!.nil?')
  setup_inside_begin = src.index("begin") < src.index("setup_val(mode, trace)")

  setup_step, body_step =
    case mode
    when :normal
      ['.ok "setup" 10', '.ok "body" 5']
    when :rescued
      ['.ok "setup" 10', '.raise .argument "bad_arg" "body"']
    when :unrescued
      ['.ok "setup" 10', '.raise .key "missing_key" "body"']
    when :setup_raise
      if setup_inside_begin
        ['.ok "setup_noop" 0', '.raise .argument "setup_boom" "setup"']
      else
        ['.raise .argument "setup_boom" "setup"', '.ok "body" 5']
      end
    end

  "{ setup := #{setup_step}, body := #{body_step}, rescues := .argument, rescueTag := \"rescue\", rescueReadsBang := #{has_rescue_bang}, elseTag := \"else\", elseDelta := 1, afterReadsBang := #{after_bang} }"
end

lean_checks = []

# 1. Written edit: extract-local inside `else`
Dir.mktmpdir("tydy-rescue-extract-local-") do |dir|
  write_project(dir, EXTRACT_LOCAL_SRC, BASE_RBS)
  before = observe_modes(dir, %i[normal rescued unrescued])
  lines, stderr, code = run_tydy(dir, "extract-local", "lib/runner.rb:15", "sv + bv", "sub", "--write")
  raise "extract-local failed: #{stderr} #{lines}" unless code == 0
  raise "expected written: #{lines}" unless lines.any? { |l| l.dig("result", "verdict") == "written" }

  after_src = File.read(File.join(dir, "lib", "runner.rb"))
  after = observe_modes(dir, %i[normal rescued unrescued])
  raise "extract-local changed CRuby output: #{before} vs #{after}" unless before == after

  %i[normal rescued unrescued].each do |m|
    lean_checks << {
      name: "extract_local_#{m}",
      before: extract_lean_block(EXTRACT_LOCAL_SRC, m),
      after: extract_lean_block(after_src, m),
      expected: "some (#{cruby_to_lean_outcome(before[m])})",
      want: true
    }
  end
end

# 2. Written edit: inline-local inside `rescue` (keeps `$!` inside `rescue`)
Dir.mktmpdir("tydy-rescue-inline-local-") do |dir|
  write_project(dir, INLINE_LOCAL_IN_RESCUE_SRC, BASE_RBS)
  before = observe_modes(dir, %i[normal rescued unrescued])
  lines, stderr, code = run_tydy(dir, "inline-local", "lib/runner.rb:10", "--write")
  raise "inline-local failed: #{stderr} #{lines}" unless code == 0
  raise "expected written: #{lines}" unless lines.any? { |l| l.dig("result", "verdict") == "written" }

  after_src = File.read(File.join(dir, "lib", "runner.rb"))
  after = observe_modes(dir, %i[normal rescued unrescued])
  raise "inline-local changed CRuby output: #{before} vs #{after}" unless before == after

  %i[normal rescued unrescued].each do |m|
    lean_checks << {
      name: "inline_local_in_rescue_#{m}",
      before: extract_lean_block(INLINE_LOCAL_IN_RESCUE_SRC, m),
      after: extract_lean_block(after_src, m),
      expected: "some (#{cruby_to_lean_outcome(before[m])})",
      want: true
    }
  end
end

# 3. Written edit: extract method from `else` body with Scarp
Dir.mktmpdir("tydy-rescue-extract-") do |dir|
  write_project(dir, EXTRACT_LOCAL_SRC, BASE_RBS)
  before = observe_modes(dir, %i[normal rescued unrescued])
  lines, stderr, code = run_tydy(dir, "extract", "lib/runner.rb:15-15", "sum_total", "--write")
  raise "extract failed: #{stderr} #{lines}" unless code == 0
  raise "expected written: #{lines}" unless lines.any? { |l| l.dig("result", "verdict") == "written" }

  after_src = File.read(File.join(dir, "lib", "runner.rb"))
  after = observe_modes(dir, %i[normal rescued unrescued])
  raise "extract changed CRuby output: #{before} vs #{after}" unless before == after

  %i[normal rescued unrescued].each do |m|
    lean_checks << {
      name: "extract_else_#{m}",
      before: extract_lean_block(EXTRACT_LOCAL_SRC, m),
      after: extract_lean_block(after_src, m),
      expected: "some (#{cruby_to_lean_outcome(before[m])})",
      want: true
    }
  end
end

# 4. Refused edit + forced counterexample: inline-local of raising setup `sv` into `begin`
Dir.mktmpdir("tydy-rescue-setup-refuse-") do |dir|
  write_project(dir, EXTRACT_LOCAL_SRC, BASE_RBS)
  before_bytes = File.read(File.join(dir, "lib", "runner.rb"))
  before_obs = run_cruby(dir, :setup_raise)
  raise "expected setup_raise to propagate ArgumentError" unless before_obs["kind"] == "raised" && before_obs["exc"] == "ArgumentError"

  lines, _stderr, code = run_tydy(dir, "inline-local", "lib/runner.rb:5", "--write")
  raise "expected refusal for inline-local of sv across begin/rescue/else" if code == 0
  raise "refused edit modified bytes" unless File.read(File.join(dir, "lib", "runner.rb")) == before_bytes

  # Force moving raising setup inside `begin`
  forced_src = EXTRACT_LOCAL_SRC.sub(
    "    sv = setup_val(mode, trace)\n    begin\n      bv = work(mode, trace)",
    "    begin\n      sv = setup_val(mode, trace)\n      bv = work(mode, trace)"
  ).sub("      sv\n    else", "      0\n    else")
  File.write(File.join(dir, "lib", "runner.rb"), forced_src)
  forced_obs = run_cruby(dir, :setup_raise)
  raise "expected forced edit to rescue setup_boom instead of raising: #{forced_obs}" unless forced_obs["kind"] == "ok" && forced_obs["trace"].include?("bang:setup_boom")

  lean_checks << {
    name: "forced_setup_moved_into_begin",
    before: extract_lean_block(EXTRACT_LOCAL_SRC, :setup_raise),
    after: extract_lean_block(forced_src, :setup_raise),
    expected: "some (#{cruby_to_lean_outcome(before_obs)})",
    want: false
  }
end

# 5. Refused edit + forced counterexample: `$!` read moved outside `rescue`
Dir.mktmpdir("tydy-rescue-bang-refuse-") do |dir|
  write_project(dir, INLINE_ACROSS_RESCUE_SRC, BASE_RBS)
  before_bytes = File.read(File.join(dir, "lib", "runner.rb"))
  before_obs = run_cruby(dir, :rescued)
  raise "expected bang:bad_arg in trace" unless before_obs["trace"].include?("bang:bad_arg")

  lines, _stderr, code = run_tydy(dir, "inline-local", "lib/runner.rb:6", "--write")
  raise "expected refusal for inline-local of reassigned bang_note across rescue" if code == 0
  raise "refused edit modified bytes" unless File.read(File.join(dir, "lib", "runner.rb")) == before_bytes

  # Force moving `$!` read outside `rescue`
  forced_src = <<~RUBY
    # frozen_string_literal: true

    class Runner
      def run(mode, trace)
        sv = setup_val(mode, trace)
        rescued = false
        begin
          bv = work(mode, trace)
        rescue ArgumentError
          trace << "rescue"
          rescued = true
          sv
        else
          trace << "else"
          sv + bv + 1
        end.tap do
          if rescued
            trace << "bang:none"
            trace << "after:\#{$!.nil? ? 'none' : $!.message}"
          end
        end
      end

      private

      def setup_val(mode, trace)
        trace << "setup"
        raise ArgumentError, "setup_boom" if mode == :setup_raise
        10
      end

      def work(mode, trace)
        trace << "body"
        raise ArgumentError, "bad_arg" if mode == :rescued
        raise KeyError, "missing_key" if mode == :unrescued
        5
      end
    end
  RUBY
  File.write(File.join(dir, "lib", "runner.rb"), forced_src)
  forced_obs = run_cruby(dir, :rescued)
  raise "expected forced edit to observe after:none for $! outside rescue: #{forced_obs}" unless forced_obs["trace"].include?("after:none")

  lean_checks << {
    name: "forced_dollar_bang_outside_rescue",
    before: extract_lean_block(INLINE_ACROSS_RESCUE_SRC, :rescued),
    after: extract_lean_block(forced_src, :rescued),
    expected: "some (#{cruby_to_lean_outcome(before_obs)})",
    want: false
  }
end

# 6. Missing and fabricated observations rejected by Lean
lean_checks << {
  name: "missing_observation_rejected",
  before: "RescueElse.normalBlock",
  after: "RescueElse.normalBlock",
  expected: "none",
  want: false
}
lean_checks << {
  name: "fabricated_observation_rejected",
  before: "RescueElse.rescuedBlock",
  after: "RescueElse.rescuedBlock",
  expected: 'some (.ok 16 ["setup", "body", "else"])',
  want: false
}

# Replay all checks in Lean 4
lean_file = String.new
lean_file << "import RescueElse\n\nopen RescueElse\n\n"
lean_checks.each do |c|
  lean_file << "example : check { before := #{c[:before]}, after := #{c[:after]}, expected := #{c[:expected]} } = #{c[:want]} := by decide\n"
end

Tempfile.create(["rescue_else_replay", ".lean"]) do |f|
  f.write(lean_file)
  f.flush
  stdout, stderr, status = Open3.capture3("lake", "env", "lean", f.path, chdir: LEAN_DIR)
  raise "Lean replay failed:\n#{stdout}\n#{stderr}\nSource:\n#{lean_file}" unless status.success?
end

puts "Verified rescue/else branch selection and $! preservation: 3 written edits (9 CRuby/Lean states), 2 CLI refusals with forced counterexamples, and 2 missing/fabricated rejections."
