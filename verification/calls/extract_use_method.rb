# frozen_string_literal: true

# Verify tydy extract and tydy use-method with scarp, CRuby, and Lean:
# local dataflow, nullable early-return flag, yield refusal, pure local
# use-method, and stateful double-evaluation counterexample.
require "fileutils"
require "json"
require "open3"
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

def run_cli(source, signature, command, refusal: nil)
  Dir.mktmpdir("extract-use-method") do |dir|
    %w[lib sig].each { Dir.mkdir(File.join(dir, _1)) }
    FileUtils.cp(File.join(__dir__, "../../test/fixtures/shop/Steepfile"), dir)
    ruby_path = File.join(dir, "lib/sample.rb")
    rbs_path = File.join(dir, "sig/sample.rbs")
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
    actual_ruby
  end
end

def eval_in_module(source, expr)
  mod = Module.new
  mod.module_eval(source)
  mod.module_eval(expr).inspect
rescue StandardError => e
  "#{e.class.name}:#{e.message.lines.first.to_s.strip}"
end

cases = []

# 1. Extract normal cut with incoming/outgoing locals
ext_src = <<~RUBY
  class Sample
    def receipt(subtotal, tax)
      taxed = subtotal * (100 + tax) / 100
      rounded = taxed.round(-1)
      "\#{rounded} yen"
    end
  end
RUBY
ext_rbs = <<~RBS
  class Sample
    def receipt: (Integer subtotal, Integer tax) -> String
  end
RBS
ext_after = run_cli(ext_src, ext_rbs, ["extract", "lib/sample.rb:3-4", "tax_rounded"])
abort "expected private def tax_rounded" unless ext_after.include?("private def tax_rounded(")
ext_before_obs = eval_in_module(ext_src, "Sample.new.receipt(125, 10)")
ext_after_obs = eval_in_module(ext_after, "Sample.new.receipt(125, 10)")
abort "extract normal diverged" unless ext_before_obs == ext_after_obs
cases << { cmd: ".extract", written: true, before: ext_before_obs, after: ext_after_obs }

# 2. Extract nullable early return (preserves return nil vs fallthrough)
early_src = <<~RUBY
  class Sample
    def lookup(n)
      return nil if n < 0
      return n if n == 0
      n + 10
    end
  end
RUBY
early_rbs = <<~RBS
  class Sample
    def lookup: (Integer n) -> Integer?
  end
RBS
early_after = run_cli(early_src, early_rbs, ["extract", "lib/sample.rb:3-4", "guard_nonpositive"])
early_before_obs = eval_in_module(early_src, "[-1, 0, 5].map { Sample.new.lookup(_1) }")
early_after_obs = eval_in_module(early_after, "[-1, 0, 5].map { Sample.new.lookup(_1) }")
abort "extract early return diverged: #{early_before_obs} vs #{early_after_obs}" unless early_before_obs == early_after_obs
cases << { cmd: ".extract", written: true, before: early_before_obs, after: early_after_obs }

# 3. Refused extract with yield + forced CRuby LocalJumpError counterexample
yield_src = <<~RUBY
  class Sample
    def wrap(x)
      y = yield(x)
      y + 1
    end
  end
RUBY
yield_rbs = <<~RBS
  class Sample
    def wrap: (Integer x) { (Integer) -> Integer } -> Integer
  end
RBS
run_cli(yield_src, yield_rbs, ["extract", "lib/sample.rb:3", "step"], refusal: "yield")
yield_forced = <<~RUBY
  class Sample
    def wrap(x)
      y = step(x)
      y + 1
    end

    private def step(x)
      yield(x)
    end
  end
RUBY
yield_before_obs = eval_in_module(yield_src, "Sample.new.wrap(4) { |v| v * 2 }")
yield_after_obs = eval_in_module(yield_forced, "Sample.new.wrap(4) { |v| v * 2 }")
abort "expected yield LocalJumpError divergence" if yield_before_obs == yield_after_obs
cases << { cmd: ".extract", written: false, before: yield_before_obs, after: yield_after_obs }

# 4. Passing use-method on a local variable
use_src = <<~RUBY
  class Row
    attr_reader :price, :qty
    def initialize(price, qty)
      @price = price
      @qty = qty
    end
  end

  class Sample
    def bill(row)
      row.price * row.qty
    end

    private def line_total(row)
      row.price * row.qty
    end
  end
RUBY
use_rbs = <<~RBS
  class Row
    attr_reader price: Integer
    attr_reader qty: Integer
    def initialize: (Integer price, Integer qty) -> void
  end

  class Sample
    def bill: (Row row) -> Integer
    private def line_total: (Row row) -> Integer
  end
RBS
use_after = run_cli(use_src, use_rbs, ["use-method", "Sample#line_total", "lib/sample.rb:11"])
abort "expected line_total(row) rewrite" unless use_after.include?("line_total(row)")
use_before_obs = eval_in_module(use_src, "Sample.new.bill(Row.new(12, 3))")
use_after_obs = eval_in_module(use_after, "Sample.new.bill(Row.new(12, 3))")
abort "use-method local diverged" unless use_before_obs == use_after_obs
cases << { cmd: ".useMethod", written: true, before: use_before_obs, after: use_after_obs }

# 5. Refused use-method on stateful call evaluated twice + forced CRuby counterexample
stateful_src = <<~RUBY
  class Row
    attr_reader :price, :qty
    def initialize(price, qty)
      @price = price
      @qty = qty
    end
  end

  class Sample
    def initialize
      @rows = [Row.new(10, 2), Row.new(100, 5)]
    end

    def bill
      next_row.price * next_row.qty
    end

    private def next_row
      @rows.shift || Row.new(0, 0)
    end

    private def line_total(row)
      row.price * row.qty
    end
  end
RUBY
stateful_rbs = <<~RBS
  class Row
    attr_reader price: Integer
    attr_reader qty: Integer
    def initialize: (Integer price, Integer qty) -> void
  end

  class Sample
    @rows: Array[Row]
    def initialize: () -> void
    def bill: () -> Integer
    private def next_row: () -> Row
    private def line_total: (Row row) -> Integer
  end
RBS
run_cli(stateful_src, stateful_rbs, ["use-method", "Sample#line_total", "lib/sample.rb:15"], refusal: "same local")
stateful_forced = stateful_src.sub("next_row.price * next_row.qty", "line_total(next_row)")
stateful_before_obs = eval_in_module(stateful_src, "Sample.new.bill")
stateful_after_obs = eval_in_module(stateful_forced, "Sample.new.bill")
abort "expected stateful use-method divergence" if stateful_before_obs == stateful_after_obs
cases << { cmd: ".useMethod", written: false, before: stateful_before_obs, after: stateful_after_obs }

lean_lines = ["import ExtractUseMethod", "open ExtractUseMethod", ""]
cases.each_with_index do |c, i|
  lean_lines << "example : valid { command := #{c[:cmd]}, written := #{c[:written]}, beforeObserved := some #{c[:before].inspect}, afterObserved := some #{c[:after].inspect} } = true := by decide -- case #{i + 1}"
end
lean_lines << "example : valid { command := .extract, written := true, beforeObserved := some \"9\", afterObserved := none } = false := by decide"
lean_lines << "example : valid { command := .useMethod, written := true, beforeObserved := some \"50\", afterObserved := some \"20\" } = false := by decide"

lean_dir = File.expand_path("../lean", __dir__)
Dir.mktmpdir("extract-use-method-lean") do |tmp|
  cert = File.join(tmp, "ExtractUseMethodCert.lean")
  File.write(cert, lean_lines.join("\n") + "\n")
  out, err, status = Open3.capture3("lake", "env", "lean", "-DwarningAsError=true", cert, chdir: lean_dir)
  abort "Lean certificate failed:\n#{out}\n#{err}" unless status.success?
end

puts "extract_use_method: #{cases.size} cases verified (3 written, 2 refused + CRuby counterexamples, Lean certified)"
