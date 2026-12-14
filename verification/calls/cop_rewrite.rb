# frozen_string_literal: true

# Verify tydy cop --write across Style/ArrayFirstLast, Style/NumericPredicate,
# Performance/Count, and Style/HashEachMethods using scarp, CRuby, and Lean.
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

def run_cop(source, signature, cop, at: nil, refusal: nil)
  Dir.mktmpdir("cop-rewrite") do |dir|
    %w[lib sig].each { Dir.mkdir(File.join(dir, _1)) }
    FileUtils.cp(File.join(__dir__, "../../test/fixtures/shop/Steepfile"), dir)
    ruby_path = File.join(dir, "lib/sample.rb")
    rbs_path = File.join(dir, "sig/sample.rbs")
    File.write(ruby_path, source)
    File.write(rbs_path, signature)
    cmd = ["cop", cop, *(at ? [at] : []), "--write", "--root", dir, "--checker", SCARP_BIN]
    out = StringIO.new
    err = StringIO.new
    status = Tydy::CLI.new(out, err).run(cmd)
    abort "tydy failed:\n#{out.string}\n#{err.string}" if status == 2
    result = JSON.parse(out.string.lines.last).fetch("result")
    actual = File.read(ruby_path)
    if refusal
      unless status == 1 && result["verdict"] == "refused" && out.string.include?(refusal)
        abort "expected refusal #{refusal.inspect} for #{cop}, got:\n#{out.string}"
      end
      abort "refusal modified file for #{cop}" unless actual == source
    else
      unless status.zero? && result.values_at("verdict", "proof") == %w[written checked]
        abort "expected written/checked for #{cop}, got:\n#{out.string}"
      end
    end
    actual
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

# 1. Style/ArrayFirstLast: passing write and subclass counterexample
arr_src = <<~RUBY
  class Sample
    def heads(items)
      [items[0], items[-1]]
    end
  end
RUBY
arr_rbs = <<~RBS
  class Sample
    def heads: (Array[String] items) -> Array[String?]
  end
RBS
arr_after = run_cop(arr_src, arr_rbs, "Style/ArrayFirstLast", at: "lib/sample.rb:3")
abort "expected first/last rewrite" unless arr_after.include?("[items.first, items.last]")
arr_obs_before = eval_in_module(arr_src, '[[], ["a"], ["a", "b"]].map { Sample.new.heads(_1) }')
arr_obs_after = eval_in_module(arr_after, '[[], ["a"], ["a", "b"]].map { Sample.new.heads(_1) }')
abort "arrayFirstLast diverged: #{arr_obs_before} vs #{arr_obs_after}" unless arr_obs_before == arr_obs_after
cases << { cop: ".arrayFirstLast", written: true, before: arr_obs_before, after: arr_obs_after }

arr_bad_src = <<~RUBY
  class CustomArray < Array
    def first
      "override"
    end
  end

  class Sample
    def head(items)
      items[0]
    end
  end
RUBY
arr_bad_rbs = <<~RBS
  class CustomArray < Array[String]
    def first: () -> String
  end

  class Sample
    def head: (Array[String] items) -> String?
  end
RBS
run_cop(arr_bad_src, arr_bad_rbs, "Style/ArrayFirstLast", at: "lib/sample.rb:9", refusal: "subclasses ::Array")
arr_forced = arr_bad_src.sub("items[0]", "items.first")
arr_bad_before = eval_in_module(arr_bad_src, 'Sample.new.head(CustomArray.new(["a"]))')
arr_bad_after = eval_in_module(arr_forced, 'Sample.new.head(CustomArray.new(["a"]))')
abort "expected CustomArray divergence" if arr_bad_before == arr_bad_after
cases << { cop: ".arrayFirstLast", written: false, before: arr_bad_before, after: arr_bad_after }

# 2. Style/NumericPredicate: passing write and nil == 0 counterexample
num_src = <<~RUBY
  class Sample
    def zero_check(n)
      n == 0
    end
  end
RUBY
num_rbs = <<~RBS
  class Sample
    def zero_check: (Integer n) -> bool
  end
RBS
num_after = run_cop(num_src, num_rbs, "Style/NumericPredicate", at: "lib/sample.rb:3")
abort "expected zero? rewrite" unless num_after.include?("n.zero?")
num_obs_before = eval_in_module(num_src, '[-1, 0, 2].map { Sample.new.zero_check(_1) }')
num_obs_after = eval_in_module(num_after, '[-1, 0, 2].map { Sample.new.zero_check(_1) }')
abort "numericPredicate diverged" unless num_obs_before == num_obs_after
cases << { cop: ".numericPredicate", written: true, before: num_obs_before, after: num_obs_after }

num_bad_src = <<~RUBY
  class Sample
    def zero_check(n)
      n == 0
    end
  end
RUBY
num_bad_rbs = <<~RBS
  class Sample
    def zero_check: (Integer? n) -> bool
  end
RBS
run_cop(num_bad_src, num_bad_rbs, "Style/NumericPredicate", at: "lib/sample.rb:3", refusal: "is not ::Integer")
num_forced = num_bad_src.sub("n == 0", "n.zero?")
num_bad_before = eval_in_module(num_bad_src, "Sample.new.zero_check(nil)")
num_bad_after = eval_in_module(num_forced, "Sample.new.zero_check(nil)")
abort "expected nil == 0 divergence" if num_bad_before == num_bad_after
cases << { cop: ".numericPredicate", written: false, before: num_bad_before, after: num_bad_after }

# 3. Performance/Count: passing write and break counterexample
cnt_src = <<~RUBY
  class Sample
    def positives(xs)
      xs.select { |x| x > 0 }.count
    end
  end
RUBY
cnt_rbs = <<~RBS
  class Sample
    def positives: (Array[Integer] xs) -> Integer
  end
RBS
cnt_after = run_cop(cnt_src, cnt_rbs, "Performance/Count", at: "lib/sample.rb:3")
abort "expected count rewrite" unless cnt_after.include?("xs.count { |x| x > 0 }")
cnt_obs_before = eval_in_module(cnt_src, "Sample.new.positives([-1, 0, 2, 5])")
cnt_obs_after = eval_in_module(cnt_after, "Sample.new.positives([-1, 0, 2, 5])")
abort "performanceCount diverged" unless cnt_obs_before == cnt_obs_after
cases << { cop: ".performanceCount", written: true, before: cnt_obs_before, after: cnt_obs_after }

cnt_bad_src = <<~RUBY
  class Sample
    def positives(xs)
      xs.select { |x| break 7 if x > 2; x > 0 }.count
    end
  end
RUBY
cnt_bad_rbs = <<~RBS
  class Sample
    def positives: (Array[Integer] xs) -> untyped
  end
RBS
run_cop(cnt_bad_src, cnt_bad_rbs, "Performance/Count", at: "lib/sample.rb:3", refusal: "break")
cnt_forced = cnt_bad_src.sub("xs.select { |x| break 7 if x > 2; x > 0 }.count", "xs.count { |x| break 7 if x > 2; x > 0 }")
cnt_bad_before = eval_in_module(cnt_bad_src, "Sample.new.positives([1, 3])")
cnt_bad_after = eval_in_module(cnt_forced, "Sample.new.positives([1, 3])")
abort "expected select.count break divergence" if cnt_bad_before == cnt_bad_after
cases << { cop: ".performanceCount", written: false, before: cnt_bad_before, after: cnt_bad_after }

# 4. Style/HashEachMethods: passing write and keys.each return-value counterexample
hash_src = <<~RUBY
  class Sample
    def collect_keys(map)
      out = [] #: Array[String]
      ret = map.each { |k, _v| out << k }
      [out, ret.class.name]
    end
  end
RUBY
hash_rbs = <<~RBS
  class Sample
    def collect_keys: (Hash[String, Integer] map) -> [Array[String], String?]
  end
RBS
hash_after = run_cop(hash_src, hash_rbs, "Style/HashEachMethods", at: "lib/sample.rb:4")
abort "expected each_key rewrite" unless hash_after.include?("map.each_key { |k| out << k }")
hash_obs_before = eval_in_module(hash_src, 'Sample.new.collect_keys({ "a" => 1, "b" => 2 })')
hash_obs_after = eval_in_module(hash_after, 'Sample.new.collect_keys({ "a" => 1, "b" => 2 })')
abort "hashEachMethods diverged" unless hash_obs_before == hash_obs_after
cases << { cop: ".hashEachMethods", written: true, before: hash_obs_before, after: hash_obs_after }

hash_bad_src = <<~RUBY
  class Sample
    def collect_keys(map)
      out = [] #: Array[String]
      ret = map.keys.each { |k| out << k }
      [out, ret.class.name]
    end
  end
RUBY
hash_bad_rbs = <<~RBS
  class Sample
    def collect_keys: (Hash[String, Integer] map) -> [Array[String], String?]
  end
RBS
run_cop(hash_bad_src, hash_bad_rbs, "Style/HashEachMethods", at: "lib/sample.rb:4", refusal: "keys.each")
hash_forced = hash_bad_src.sub("map.keys.each", "map.each_key")
hash_bad_before = eval_in_module(hash_bad_src, 'Sample.new.collect_keys({ "a" => 1 })')
hash_bad_after = eval_in_module(hash_forced, 'Sample.new.collect_keys({ "a" => 1 })')
abort "expected keys.each divergence" if hash_bad_before == hash_bad_after
cases << { cop: ".hashEachMethods", written: false, before: hash_bad_before, after: hash_bad_after }

lean_lines = ["import CopRewrite", "open CopRewrite", ""]
cases.each_with_index do |c, i|
  lean_lines << "example : valid { cop := #{c[:cop]}, written := #{c[:written]}, beforeObserved := some #{c[:before].inspect}, afterObserved := some #{c[:after].inspect} } = true := by decide -- case #{i + 1}"
end
lean_lines << "example : valid { cop := .numericPredicate, written := true, beforeObserved := some \"false\", afterObserved := none } = false := by decide"
lean_lines << "example : valid { cop := .numericPredicate, written := true, beforeObserved := some \"false\", afterObserved := some \"NoMethodError\" } = false := by decide"

lean_dir = File.expand_path("../lean", __dir__)
Dir.mktmpdir("cop-lean") do |tmp|
  cert = File.join(tmp, "CopRewriteCert.lean")
  File.write(cert, lean_lines.join("\n") + "\n")
  out, err, status = Open3.capture3("lake", "env", "lean", "-DwarningAsError=true", cert, chdir: lean_dir)
  abort "Lean certificate failed:\n#{out}\n#{err}" unless status.success?
end

puts "cop_rewrite: #{cases.size} cases verified (4 written, 4 refused + CRuby counterexamples, Lean certified)"
