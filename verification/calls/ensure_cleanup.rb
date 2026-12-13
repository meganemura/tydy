# frozen_string_literal: true

# Verify begin ... ensure cleanup order and Exception#cause preservation under
# extract-local, inline-local, extract, and inline using scarp, CRuby, and Lean.
require "fileutils"
require "json"
require "prism"
require "stringio"
require "tmpdir"
require_relative "../support/direct_shop"

def scarp_command
  path = ENV["SCARP"] || ENV["TYDY_TEST_CHECKER"]
  return path if path && !path.empty?

  begin
    require "scarp"
    Scarp.executable
  rescue LoadError
    abort "set SCARP to the scarp binary"
  end
end

SCARP_BIN = scarp_command.freeze

RBS_BASE = <<~RBS.freeze
  class PrimaryError < StandardError
  end
  class CleanupError < StandardError
  end
  class StepError < StandardError
  end
  class Task
    def run: (Array[Symbol] log, bool fail_body, bool fail_cleanup) -> Integer
    def prepare: (Array[Symbol] log, bool fail_now) -> Integer
    def work: (Array[Symbol] log, bool fail_now) -> Integer
    def finish: (Array[Symbol] log, Integer token, bool fail_now) -> void
    def step: (Array[Symbol] log, bool fail_now) -> Integer
  end
RBS

HELPERS = <<~RUBY.freeze
  def prepare(log, fail_now)
    log << :prepare
    raise CleanupError, "prepare" if fail_now
    1
  end

  def work(log, fail_now)
    log << :work
    raise PrimaryError, "work" if fail_now
    7
  end

  def finish(log, token, fail_now)
    log << :finish
    raise CleanupError, "finish" if fail_now
  end

  def step(log, fail_now)
    log << :step
    raise StepError, "step" if fail_now
    2
  end
RUBY

def build_source(run_body, extra_methods = "")
  <<~RUBY
    class PrimaryError < StandardError; end
    class CleanupError < StandardError; end
    class StepError < StandardError; end
    class Task
      def run(log, fail_body, fail_cleanup)
    #{run_body.lines.map { |l| "    #{l}" }.join}  end
    #{extra_methods}
    #{HELPERS.lines.map { |l| l.strip.empty? ? "\n" : "  #{l}" }.join}end
  RUBY
end

def run_cli(source, signature, command, refusal: nil)
  Dir.mktmpdir("ensure-cleanup") do |dir|
    %w[lib sig].each { Dir.mkdir(File.join(dir, _1)) }
    FileUtils.cp(File.join(__dir__, "../../test/fixtures/shop/Steepfile"), dir)
    ruby_path = File.join(dir, "lib/task.rb")
    rbs_path = File.join(dir, "sig/task.rbs")
    File.write(ruby_path, source)
    File.write(rbs_path, signature)
    out = StringIO.new
    err = StringIO.new
    status = Tydy::CLI.new(out, err).run([*command, "--write", "--root", dir, "--checker", SCARP_BIN])
    abort "tydy failed:\n#{out.string}\n#{err.string}" if status == 2
    result = JSON.parse(out.string.lines.last).fetch("result")
    actual_ruby = File.read(ruby_path)
    actual_rbs = File.read(rbs_path)
    if refusal
      unless status == 1 && result["verdict"] == "refused" && out.string.include?(refusal)
        abort "expected refusal #{refusal.inspect}, got:\n#{out.string}"
      end
      abort "refusal modified files" unless actual_ruby == source && actual_rbs == signature
    else
      unless status.zero? && result.values_at("verdict", "proof") == %w[written checked]
        abort "expected written/checked, got:\n#{out.string}"
      end
    end
    [actual_ruby, actual_rbs]
  end
end

# Independently observe CRuby return value, exception class, Exception#cause, and log.
def observe_cruby(source, fail_body, fail_cleanup)
  mod = Module.new
  mod.module_eval(source)
  log = []
  begin
    value = mod::Task.new.run(log, fail_body, fail_cleanup)
    { value: value, error: nil, cause: nil, log: log }
  rescue StandardError => e
    {
      value: nil,
      error: e.class.name.split("::").last,
      cause: e.cause&.class&.name&.split("::")&.last,
      log: log
    }
  end
end

# Independently extract the step list for a small call/assignment statement in Task.
def extract_expr_steps(node, fail_body, fail_cleanup)
  case node
  when Prism::LocalVariableReadNode, Prism::FalseNode, Prism::TrueNode, Prism::IntegerNode
    []
  when Prism::LocalVariableWriteNode
    extract_expr_steps(node.value, fail_body, fail_cleanup)
  when Prism::CallNode
    steps = []
    steps.concat(extract_expr_steps(node.receiver, fail_body, fail_cleanup)) if node.receiver
    (node.arguments&.arguments || []).each do |arg|
      steps.concat(extract_expr_steps(arg, fail_body, fail_cleanup))
    end
    case node.name
    when :prepare
      flag = eval_flag(node.arguments.arguments[1], fail_body, fail_cleanup)
      steps << { label: "prepare", fail: flag ? "cleanup" : nil, value: 1 }
    when :work
      flag = eval_flag(node.arguments.arguments[1], fail_body, fail_cleanup)
      steps << { label: "work", fail: flag ? "primary" : nil, value: 7 }
    when :finish
      flag = eval_flag(node.arguments.arguments[2], fail_body, fail_cleanup)
      steps << { label: "finish", fail: flag ? "cleanup" : nil, value: 0 }
    when :step
      flag = eval_flag(node.arguments.arguments[1], fail_body, fail_cleanup)
      steps << { label: "step", fail: flag ? "step" : nil, value: 2 }
    when :+
      # Binary + has no side effect beyond its operands on Integer.
    else
      raise ArgumentError, "unsupported call #{node.name}"
    end
    steps
  else
    raise ArgumentError, "unsupported expression node #{node.class}"
  end
end

def eval_flag(node, fail_body, fail_cleanup)
  case node
  when Prism::FalseNode then false
  when Prism::TrueNode then true
  when Prism::LocalVariableReadNode
    case node.name
    when :fail_body then fail_body
    when :fail_cleanup then fail_cleanup
    else raise ArgumentError, "unsupported flag #{node.name}"
    end
  else
    raise ArgumentError, "unsupported flag node #{node.class}"
  end
end

# Independently extract EnsureCleanup.Prog from Prism AST of Task#run (following one helper if extracted).
def extract_prog(source, fail_body, fail_cleanup)
  parsed = Prism.parse(source)
  abort "parse failed" unless parsed.success?
  task = parsed.value.statements.body.find { _1.is_a?(Prism::ClassNode) && _1.name == :Task }
  abort "missing Task class" unless task
  defs = {}
  task.body.body.each do |node|
    if node.is_a?(Prism::DefNode)
      defs[node.name] = node
    elsif node.is_a?(Prism::CallNode) && node.name == :private &&
          node.arguments&.arguments&.first.is_a?(Prism::DefNode)
      d = node.arguments.arguments.first
      defs[d.name] = d
    end
  end
  run_def = defs.fetch(:run)
  stmts = run_def.body.body
  # If Task#run delegates to an extracted helper `guarded(...)`, inspect its body.
  if stmts.size == 1 && stmts.first.is_a?(Prism::CallNode) && defs.key?(stmts.first.name)
    stmts = defs.fetch(stmts.first.name).body.body
  end
  begin_idx = stmts.index { _1.is_a?(Prism::BeginNode) }
  abort "missing begin..ensure" unless begin_idx
  before_steps = stmts[0...begin_idx].flat_map { extract_expr_steps(_1, fail_body, fail_cleanup) }
  begin_node = stmts[begin_idx]
  body_steps = (begin_node.statements&.body || []).flat_map { extract_expr_steps(_1, fail_body, fail_cleanup) }
  ensure_steps = (begin_node.ensure_clause&.statements&.body || []).flat_map { extract_expr_steps(_1, fail_body, fail_cleanup) }
  { before: before_steps, body: body_steps, ensure_steps: ensure_steps }
end

def lean_error(name)
  case name
  when "PrimaryError", "primary" then ".primary"
  when "CleanupError", "cleanup" then ".cleanup"
  when "StepError", "step" then ".step"
  else raise ArgumentError, "unknown error #{name.inspect}"
  end
end

def lean_step(s)
  fail_str = s[:fail] ? "some #{lean_error(s[:fail])}" : "none"
  "⟨#{s[:label].inspect}, #{fail_str}, #{s[:value]}⟩"
end

def lean_prog(p)
  before = "[#{p[:before].map { lean_step(_1) }.join(', ')}]"
  body = "[#{p[:body].map { lean_step(_1) }.join(', ')}]"
  ens = "[#{p[:ensure_steps].map { lean_step(_1) }.join(', ')}]"
  "⟨#{before}, #{body}, #{ens}⟩"
end

def lean_obs(obs)
  outcome = if obs[:error]
              cause = obs[:cause] ? "some #{lean_error(obs[:cause])}" : "none"
              ".raised ⟨#{lean_error(obs[:error])}, #{cause}⟩"
            else
              ".value #{obs[:value]}"
            end
  log = "[#{obs[:log].map { _1.to_s.inspect }.join(', ')}]"
  "⟨#{outcome}, #{log}⟩"
end

def lean_side(source, fail_body, fail_cleanup)
  prog = extract_prog(source, fail_body, fail_cleanup)
  obs = observe_cruby(source, fail_body, fail_cleanup)
  [prog, obs, "⟨#{lean_prog(prog)}, some #{lean_obs(obs)}⟩"]
end

STATES = [[false, false], [true, false], [false, true], [true, true]].freeze
lean_checks = []

# 1. Written control: extract-local inside ensure.
src_ensure_call = build_source(<<~RUBY)
  begin
    work(log, fail_body)
  ensure
    finish(log, prepare(log, fail_cleanup), false)
  end
RUBY
written_extract_local, = run_cli(
  src_ensure_call, RBS_BASE,
  ["extract-local", "lib/task.rb:9", "prepare(log, fail_cleanup)", "token"]
)
STATES.each_with_index do |(fb, fc), i|
  _, ob_before, side_before = lean_side(src_ensure_call, fb, fc)
  _, ob_after, side_after = lean_side(written_extract_local, fb, fc)
  abort "extract-local changed CRuby observation for (#{fb}, #{fc})" unless ob_before == ob_after
  lean_checks << "theorem extract_local_ensure_#{i} : check #{side_before} #{side_after} = true := by decide"
end

# 2. Written control: inline-local inside ensure (inverse of control 1).
written_inline_local, = run_cli(
  written_extract_local, RBS_BASE,
  ["inline-local", "lib/task.rb:9"]
)
STATES.each_with_index do |(fb, fc), i|
  _, ob_before, side_before = lean_side(written_extract_local, fb, fc)
  _, ob_after, side_after = lean_side(written_inline_local, fb, fc)
  abort "inline-local inside ensure changed CRuby observation for (#{fb}, #{fc})" unless ob_before == ob_after
  lean_checks << "theorem inline_local_ensure_#{i} : check #{side_before} #{side_after} = true := by decide"
end

# 3. Written control: extract whole begin ... ensure into private helper `guarded`.
written_extract_method, = run_cli(
  src_ensure_call, RBS_BASE,
  ["extract", "lib/task.rb:6-10", "guarded"]
)
STATES.each_with_index do |(fb, fc), i|
  _, ob_before, side_before = lean_side(src_ensure_call, fb, fc)
  _, ob_after, side_after = lean_side(written_extract_method, fb, fc)
  abort "extract begin..ensure changed CRuby observation for (#{fb}, #{fc})" unless ob_before == ob_after
  lean_checks << "theorem extract_method_ensure_#{i} : check #{side_before} #{side_after} = true := by decide"
end

# Verify Exception#cause is actually observed as PrimaryError when both fail.
cause_obs = observe_cruby(src_ensure_call, true, true)
unless cause_obs == { value: nil, error: "CleanupError", cause: "PrimaryError", log: %i[work prepare] }
  abort "unexpected cause observation: #{cause_obs.inspect}"
end

# 4. Refused edit + forced counterexample: inline-local moving setup into ensure.
src_before_begin = build_source(<<~RUBY)
  token = prepare(log, fail_cleanup)
  begin
    work(log, fail_body)
  ensure
    finish(log, token, false)
  end
RUBY
run_cli(
  src_before_begin, RBS_BASE,
  ["inline-local", "lib/task.rb:6"],
  refusal: "other code runs between the assignment and the read"
)
# Forced bad edit: move prepare(log, fail_cleanup) into ensure.
forced_into_ensure = src_ensure_call
# On (true, false): cleanup order changes [:prepare, :work, :finish] -> [:work, :prepare, :finish].
_, ob_b1, side_b1 = lean_side(src_before_begin, true, false)
_, ob_f1, side_f1 = lean_side(forced_into_ensure, true, false)
abort "expected log order change on forced inline into ensure" unless ob_b1[:log] == %i[prepare work finish] && ob_f1[:log] == %i[work prepare finish]
lean_checks << "theorem forced_inline_order_rejected : check #{side_b1} #{side_f1} = false := by decide"

# On (true, true): original raises CleanupError with cause=nil (work never runs);
# forced edit raises CleanupError with cause=PrimaryError and log [:work, :prepare].
_, ob_b2, side_b2 = lean_side(src_before_begin, true, true)
_, ob_f2, side_f2 = lean_side(forced_into_ensure, true, true)
unless ob_b2 == { value: nil, error: "CleanupError", cause: nil, log: [:prepare] } &&
       ob_f2 == { value: nil, error: "CleanupError", cause: "PrimaryError", log: %i[work prepare] }
  abort "unexpected cause counterexample: before=#{ob_b2.inspect} forced=#{ob_f2.inspect}"
end
lean_checks << "theorem forced_inline_cause_rejected : check #{side_b2} #{side_f2} = false := by decide"

# 5. Refused edit + forced counterexample: extract-local inside ensure hoisting second operand.
src_reorder_ensure = build_source(<<~RUBY)
  begin
    work(log, fail_body)
  ensure
    finish(log, step(log, fail_cleanup) + prepare(log, false), false)
  end
RUBY
run_cli(
  src_reorder_ensure, RBS_BASE,
  ["extract-local", "lib/task.rb:9", "prepare(log, false)", "token"],
  refusal: "other code runs before the expression in its statement"
)
forced_reorder_ensure = build_source(<<~RUBY)
  begin
    work(log, fail_body)
  ensure
    token = prepare(log, false)
    finish(log, step(log, fail_cleanup) + token, false)
  end
RUBY
_, ob_rb1, side_rb1 = lean_side(src_reorder_ensure, true, false)
_, ob_rf1, side_rf1 = lean_side(forced_reorder_ensure, true, false)
unless ob_rb1[:log] == %i[work step prepare finish] && ob_rf1[:log] == %i[work prepare step finish]
  abort "unexpected reorder log: before=#{ob_rb1.inspect} forced=#{ob_rf1.inspect}"
end
lean_checks << "theorem forced_reorder_order_rejected : check #{side_rb1} #{side_rf1} = false := by decide"

_, ob_rb2, side_rb2 = lean_side(src_reorder_ensure, true, true)
_, ob_rf2, side_rf2 = lean_side(forced_reorder_ensure, true, true)
unless ob_rb2 == { value: nil, error: "StepError", cause: "PrimaryError", log: %i[work step] } &&
       ob_rf2 == { value: nil, error: "StepError", cause: "PrimaryError", log: %i[work prepare step] }
  abort "unexpected reorder cause counterexample: before=#{ob_rb2.inspect} forced=#{ob_rf2.inspect}"
end
lean_checks << "theorem forced_reorder_cause_log_rejected : check #{side_rb2} #{side_rf2} = false := by decide"

# 6. Refused edit: inline of a method whose body has ensure.
src_inline_method = build_source(
  "guarded(log, fail_body, fail_cleanup)\n",
  <<~RUBY
      def guarded(log, fail_body, fail_cleanup)
        work(log, fail_body)
      ensure
        finish(log, 1, fail_cleanup)
      end
  RUBY
)
rbs_inline_method = RBS_BASE.sub(
  "  def run:",
  "  def guarded: (Array[Symbol] log, bool fail_body, bool fail_cleanup) -> Integer\n  def run:"
)
run_cli(
  src_inline_method, rbs_inline_method,
  ["inline", "Task#guarded"],
  refusal: "the body is not one expression"
)

# 7. Fabricated and missing observation negative controls in Lean.
prog_both_fail = extract_prog(src_ensure_call, true, true)
lean_checks << "theorem missing_obs_rejected : agrees ⟨#{lean_prog(prog_both_fail)}, none⟩ = false := by decide"
lean_checks << "theorem wrong_cause_rejected : agrees ⟨#{lean_prog(prog_both_fail)}, some ⟨.raised ⟨.cleanup, none⟩, [\"work\", \"prepare\"]⟩⟩ = false := by decide"
prog_body_fail = extract_prog(src_ensure_call, true, false)
lean_checks << "theorem swapped_log_rejected : agrees ⟨#{lean_prog(prog_body_fail)}, some ⟨.raised ⟨.primary, none⟩, [\"work\", \"finish\", \"prepare\"]⟩⟩ = false := by decide"

proof = <<~LEAN
  import EnsureCleanup
  open EnsureCleanup

  #{lean_checks.join("\n")}
LEAN

DirectShop.replay(proof, true)
puts "Verified begin..ensure cleanup order and Exception#cause across 3 written edits (12 CRuby/Lean states), 3 refusals, 4 forced counterexamples, and 3 fabricated observations."
