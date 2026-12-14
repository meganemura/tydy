# frozen_string_literal: true

# Verify delete, add, param, require-keyword, omit-default, inline-param,
# group, and data-keywords with scarp, CRuby observations, forced
# counterexamples, and Lean.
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
  Dir.mktmpdir("parameter-edits") do |dir|
    %w[lib sig].each { Dir.mkdir(File.join(dir, _1)) }
    FileUtils.cp(File.join(__dir__, "../../test/fixtures/shop/Steepfile"), dir)
    ruby_path = File.join(dir, "lib/sample.rb")
    rbs_path = File.join(dir, "sig/sample.rbs")
    File.write(ruby_path, source)
    File.write(rbs_path, signature)
    out = StringIO.new
    err = StringIO.new
    status = Tydy::CLI.new(out, err).run([*command, "--write", "--root", dir, "--checker", SCARP_BIN])
    abort "tydy failed for #{command.join(' ')}:\n#{out.string}\n#{err.string}" if status == 2
    result = JSON.parse(out.string.lines.last).fetch("result")
    actual_ruby = File.read(ruby_path)
    actual_rbs = File.read(rbs_path)
    if refusal
      unless status == 1 && result["verdict"] == "refused" && out.string.include?(refusal)
        abort "expected refusal #{refusal.inspect} for #{command.join(' ')}, got:\n#{out.string}"
      end
      abort "refusal modified files" unless actual_ruby == source && actual_rbs == signature
    else
      unless status.zero? && result.values_at("verdict", "proof") == %w[written checked]
        abort "expected written/checked for #{command.join(' ')}, got:\n#{out.string}"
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

# 1. delete: unused private method removed; called method refused + CRuby counterexample
del_src = <<~RUBY
  class Sample
    def active
      42
    end

    private def unused_helper
      99
    end
  end
RUBY
del_rbs = <<~RBS
  class Sample
    def active: () -> Integer
    private def unused_helper: () -> Integer
  end
RBS
del_after = run_cli(del_src, del_rbs, ["delete", "Sample#unused_helper"])
abort "expected unused_helper removed" if del_after.include?("unused_helper")
b = eval_in_module(del_src, "Sample.new.active")
a = eval_in_module(del_after, "Sample.new.active")
abort "delete diverged" unless b == a
cases << { cmd: ".delete", written: true, before: b, after: a }

del_bad_src = <<~RUBY
  class Sample
    def active
      helper
    end

    private def helper
      99
    end
  end
RUBY
del_bad_rbs = <<~RBS
  class Sample
    def active: () -> Integer
    private def helper: () -> Integer
  end
RBS
run_cli(del_bad_src, del_bad_rbs, ["delete", "Sample#helper"], refusal: "call")
del_forced = del_bad_src.sub("  private def helper\n    99\n  end\n", "")
b = eval_in_module(del_bad_src, "Sample.new.active")
a = eval_in_module(del_forced, "Sample.new.active")
abort "expected delete called divergence" if b == a
cases << { cmd: ".delete", written: false, before: b, after: a }

# 2. add: add optional keyword with default
add_src = <<~RUBY
  class Sample
    def price(base)
      base * 2
    end

    def total
      price(10)
    end
  end
RUBY
add_rbs = <<~RBS
  class Sample
    def price: (Integer base) -> Integer
    def total: () -> Integer
  end
RBS
add_after = run_cli(add_src, add_rbs, ["add", "Sample#price", "tax", "0"])
abort "expected tax: 0" unless add_after.include?("tax: 0")
b = eval_in_module(add_src, "Sample.new.total")
a = eval_in_module(add_after, "Sample.new.total")
abort "add diverged" unless b == a
cases << { cmd: ".add", written: true, before: b, after: a }

# 3. param: rename keyword parameter and call label
param_src = <<~RUBY
  class Sample
    def bill(rate:)
      rate * 5
    end

    def run
      bill(rate: 3)
    end
  end
RUBY
param_rbs = <<~RBS
  class Sample
    def bill: (rate: Integer) -> Integer
    def run: () -> Integer
  end
RBS
param_after = run_cli(param_src, param_rbs, ["param", "Sample#bill", "rate", "fee"])
abort "expected fee: 3" unless param_after.include?("bill(fee: 3)")
b = eval_in_module(param_src, "Sample.new.run")
a = eval_in_module(param_after, "Sample.new.run")
abort "param diverged" unless b == a
cases << { cmd: ".param", written: true, before: b, after: a }

# 4. require-keyword: supply default at omitted call and make keyword required
req_src = <<~RUBY
  class Sample
    def bill(tax: 10)
      100 + tax
    end

    def run
      [bill, bill(tax: 20)]
    end
  end
RUBY
req_rbs = <<~RBS
  class Sample
    def bill: (?tax: Integer) -> Integer
    def run: () -> Array[Integer]
  end
RBS
req_after = run_cli(req_src, req_rbs, ["require-keyword", "Sample#bill", "tax"])
abort "expected bill(tax: 10)" unless req_after.include?("bill(tax: 10)")
b = eval_in_module(req_src, "Sample.new.run")
a = eval_in_module(req_after, "Sample.new.run")
abort "require-keyword diverged" unless b == a
cases << { cmd: ".requireKeyword", written: true, before: b, after: a }

# 5. omit-default: drop keyword argument equal to default
omit_src = <<~RUBY
  class Sample
    def bill(tax: 10)
      100 + tax
    end

    def run
      [bill(tax: 10), bill(tax: 20)]
    end
  end
RUBY
omit_rbs = <<~RBS
  class Sample
    def bill: (?tax: Integer) -> Integer
    def run: () -> Array[Integer]
  end
RBS
omit_after = run_cli(omit_src, omit_rbs, ["omit-default", "Sample#bill", "tax"])
abort "expected omitted default, got:\n#{omit_after}" if omit_after.include?("tax: 10") && omit_after.scan("tax: 10").size > 1
b = eval_in_module(omit_src, "Sample.new.run")
a = eval_in_module(omit_after, "Sample.new.run")
abort "omit-default diverged" unless b == a
cases << { cmd: ".omitDefault", written: true, before: b, after: a }

# 6. inline-param: fixed literal passed by every caller
inlp_src = <<~RUBY
  class Sample
    def bill(base, rate)
      base * rate
    end

    def run
      [bill(2, 10), bill(3, 10)]
    end
  end
RUBY
inlp_rbs = <<~RBS
  class Sample
    def bill: (Integer base, Integer rate) -> Integer
    def run: () -> Array[Integer]
  end
RBS
inlp_after = run_cli(inlp_src, inlp_rbs, ["inline-param", "Sample#bill", "rate"])
abort "expected rate = 10" unless inlp_after.include?("rate = 10")
b = eval_in_module(inlp_src, "Sample.new.run")
a = eval_in_module(inlp_after, "Sample.new.run")
abort "inline-param diverged" unless b == a
cases << { cmd: ".inlineParam", written: true, before: b, after: a }

# 7. group: adjacent required positionals into Data.define
grp_src = <<~RUBY
  class Sample
    def area(width, height)
      width * height
    end

    def run
      area(3, 4)
    end
  end
RUBY
grp_rbs = <<~RBS
  class Sample
    def area: (Integer width, Integer height) -> Integer
    def run: () -> Integer
  end
RBS
grp_after = run_cli(grp_src, grp_rbs, ["group", "Sample#area", "width,height", "Size"])
abort "expected Data.define" unless grp_after.include?("Size = Data.define(:width, :height)")
b = eval_in_module(grp_src, "Sample.new.run")
a = eval_in_module(grp_after, "Sample.new.run")
abort "group diverged" unless b == a
cases << { cmd: ".group", written: true, before: b, after: a }

# 8. data-keywords: positional Data.define constructor to keywords
dk_src = <<~RUBY
  Point = Data.define(:x, :y)

  class Sample
    def origin
      Point.new(1, 2)
    end
  end
RUBY
dk_rbs = <<~RBS
  class Point < Data
    attr_reader x: Integer
    attr_reader y: Integer
    def self.members: () -> [:x, :y]
    def self.new: (Integer x, Integer y) -> instance
                | (x: Integer, y: Integer) -> instance
  end

  class Sample
    def origin: () -> Point
  end
RBS
dk_after = run_cli(dk_src, dk_rbs, ["data-keywords", "lib/sample.rb:5"])
abort "expected keyword Data constructor" unless dk_after.include?("Point.new(x: 1, y: 2)")
b = eval_in_module(dk_src, "Sample.new.origin.to_h")
a = eval_in_module(dk_after, "Sample.new.origin.to_h")
abort "data-keywords diverged" unless b == a
cases << { cmd: ".dataKeywords", written: true, before: b, after: a }

lean_lines = ["import ParameterEdits", "open ParameterEdits", ""]
cases.each_with_index do |c, i|
  lean_lines << "example : valid { command := #{c[:cmd]}, written := #{c[:written]}, beforeObserved := some #{c[:before].inspect}, afterObserved := some #{c[:after].inspect} } = true := by decide -- case #{i + 1}"
end
lean_lines << "example : valid { command := .delete, written := true, beforeObserved := some \"99\", afterObserved := none } = false := by decide"
lean_lines << "example : valid { command := .omitDefault, written := true, beforeObserved := some \"120\", afterObserved := some \"110\" } = false := by decide"

lean_dir = File.expand_path("../lean", __dir__)
Dir.mktmpdir("parameter-edits-lean") do |tmp|
  cert = File.join(tmp, "ParameterEditsCert.lean")
  File.write(cert, lean_lines.join("\n") + "\n")
  out, err, status = Open3.capture3("lake", "env", "lean", "-DwarningAsError=true", cert, chdir: lean_dir)
  abort "Lean certificate failed:\n#{out}\n#{err}" unless status.success?
end

puts "parameter_edits: #{cases.size} cases verified (8 written across all 8 commands, 1 refused + CRuby counterexample, Lean certified)"
