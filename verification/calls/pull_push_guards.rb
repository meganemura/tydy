# frozen_string_literal: true

# Verify pull-up and push-down visibility, override, and super guards using
# scarp, CRuby, Prism AST extraction, and Lean.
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

def run_cli(source, signature, command, refusal: nil)
  Dir.mktmpdir("pull-push") do |dir|
    %w[lib sig].each { Dir.mkdir(File.join(dir, _1)) }
    FileUtils.cp(File.join(__dir__, "../../test/fixtures/shop/Steepfile"), dir)
    ruby_path = File.join(dir, "lib/shop.rb")
    rbs_path = File.join(dir, "sig/shop.rbs")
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

def observe_cruby(source, receivers)
  mod = Module.new
  mod.module_eval(source)
  receivers.map do |klass_name|
    obj = mod.const_get(klass_name).new
    begin
      [:ok, obj.total]
    rescue NameError
      [:no_method]
    end
  end
end

def extract_body(expr)
  case expr
  when Prism::IntegerNode
    ".const #{expr.value}"
  when Prism::CallNode
    if expr.name == :+ && expr.receiver.is_a?(Prism::ForwardingSuperNode)
      ".superAdd #{expr.arguments.arguments.first.value}"
    elsif expr.name == :+ && expr.receiver.is_a?(Prism::CallNode) && expr.receiver.receiver.nil?
      ".callHelper #{expr.receiver.name.to_s.inspect} #{expr.arguments.arguments.first.value}"
    else
      abort "unsupported body expression #{expr.slice}"
    end
  else
    abort "unsupported body node #{expr.class}"
  end
end

def extract_decls(source)
  parsed = Prism.parse(source)
  abort "parse failed" unless parsed.success?
  decls = []
  parsed.value.statements.body.each do |node|
    next unless node.is_a?(Prism::ClassNode) && %i[Base Gift].include?(node.name)

    vis = ".pub"
    (node.body&.body || []).each do |member|
      if member.is_a?(Prism::CallNode) && member.receiver.nil? && member.name == :private && member.arguments.nil?
        vis = ".priv"
      elsif member.is_a?(Prism::DefNode)
        decls << "⟨#{node.name.to_s.inspect}, #{member.name.to_s.inspect}, #{vis}, #{extract_body(member.body.body.first)}⟩"
      end
    end
  end
  decls
end

def lean_chain(klass_name)
  klass_name == "Gift" ? '["Gift", "Base"]' : '["Base"]'
end

def lean_outcome(obs)
  obs.first == :ok ? ".ok #{obs[1]}" : ".noMethod"
end

def lean_side(source, receivers)
  decls = extract_decls(source)
  obs = observe_cruby(source, receivers)
  queries = receivers.map { "⟨#{lean_chain(_1)}, \"total\"⟩" }
  side = "⟨[#{decls.join(', ')}], [#{queries.join(', ')}], some [#{obs.map { lean_outcome(_1) }.join(', ')}]⟩"
  [obs, side]
end

lean_checks = []

# 1. Clean pull-up: Gift#total -> Base#total
rb_pull = <<~RUBY
  class Base
    def base_fee
      10
    end
  end
  class Gift < Base
    def total
      base_fee + 5
    end
  end
  class Cart
    def bill(gift)
      gift.total
    end
  end
RUBY
rbs_pull = <<~RBS
  class Base
    def base_fee: () -> Integer
  end
  class Gift < Base
    def total: () -> Integer
  end
  class Cart
    def bill: (Gift) -> Integer
  end
RBS

written_pull, written_pull_rbs = run_cli(rb_pull, rbs_pull, ["pull-up", "Gift#total"])
ob_pb, side_pb = lean_side(rb_pull, ["Gift"])
ob_pa, side_pa = lean_side(written_pull, ["Gift"])
abort "pull-up changed Gift#total" unless ob_pb == [[:ok, 15]] && ob_pa == [[:ok, 15]]
lean_checks << "theorem pull_up_accepted : check #{side_pb} #{side_pa} = true := by decide"

# 2. Clean push-down: Base#total -> Gift#total (inverse of case 1)
written_push, = run_cli(written_pull, written_pull_rbs, ["push-down", "Base#total", "Gift"])
ob_dsa, side_dsa = lean_side(written_push, ["Gift"])
abort "push-down changed Gift#total" unless ob_dsa == [[:ok, 15]]
lean_checks << "theorem push_down_accepted : check #{side_pa} #{side_dsa} = true := by decide"

# 3. Refused pull-up with super override + forced bad move
rb_super = <<~RUBY
  class Base
    def total
      100
    end
  end
  class Gift < Base
    def total
      super + 5
    end
  end
  class Cart
    def bill(gift)
      gift.total
    end
  end
RUBY
rbs_super = <<~RBS
  class Base
    def total: () -> Integer
  end
  class Gift < Base
    def total: () -> Integer
  end
  class Cart
    def bill: (Gift) -> Integer
  end
RBS

run_cli(rb_super, rbs_super, ["pull-up", "Gift#total"], refusal: "overrides or is overridden")
forced_super = <<~RUBY
  class Base
    def total
      super + 5
    end
  end
  class Gift < Base
  end
  class Cart
    def bill(gift)
      gift.total
    end
  end
RUBY
ob_sb, side_sb = lean_side(rb_super, ["Gift"])
ob_sf, side_sf = lean_side(forced_super, ["Gift"])
abort "expected super pull-up to raise NoMethodError" unless ob_sb == [[:ok, 105]] && ob_sf == [[:no_method]]
lean_checks << "theorem forced_pull_up_super_rejected : check #{side_sb} #{side_sf} = false := by decide"

# 4. Refused pull-up calling subclass-only private helper + forced bad move
rb_priv = <<~RUBY
  class Base
  end
  class Gift < Base
    def total
      wrap_fee + 5
    end
    private
    def wrap_fee
      10
    end
  end
  class Cart
    def bill(gift)
      gift.total
    end
  end
RUBY
rbs_priv = <<~RBS
  class Base
  end
  class Gift < Base
    def total: () -> Integer
    private
    def wrap_fee: () -> Integer
  end
  class Cart
    def bill: (Gift) -> Integer
  end
RBS

run_cli(rb_priv, rbs_priv, ["pull-up", "Gift#total"], refusal: "which ::Base does not have")
forced_priv = <<~RUBY
  class Base
    def total
      wrap_fee + 5
    end
  end
  class Gift < Base
    private
    def wrap_fee
      10
    end
  end
  class Cart
    def bill(gift)
      gift.total
    end
  end
RUBY
ob_priv_base, side_priv_base = lean_side(forced_priv, ["Base"])
abort "expected Base.new.total to raise NoMethodError" unless ob_priv_base == [[:no_method]]
lean_checks << "theorem forced_pull_up_priv_base_fails : agrees #{side_priv_base} = true := by decide"

# 5. Refused push-down when Base caller calls Base#total + forced bad move
rb_base_call = <<~RUBY
  class Base
    def total
      10
    end
  end
  class Gift < Base
  end
  class Cart
    def bill(base)
      base.total
    end
  end
RUBY
rbs_base_call = <<~RBS
  class Base
    def total: () -> Integer
  end
  class Gift < Base
  end
  class Cart
    def bill: (Base) -> Integer
  end
RBS

run_cli(rb_base_call, rbs_base_call, ["push-down", "Base#total", "Gift"], refusal: "a call on ::Base would lose the method")
forced_push = <<~RUBY
  class Base
  end
  class Gift < Base
    def total
      10
    end
  end
  class Cart
    def bill(base)
      base.total
    end
  end
RUBY
ob_bcb, side_bcb = lean_side(rb_base_call, ["Base"])
ob_bcf, side_bcf = lean_side(forced_push, ["Base"])
abort "expected pushed-down Base#total to raise NoMethodError" unless ob_bcb == [[:ok, 10]] && ob_bcf == [[:no_method]]
lean_checks << "theorem forced_push_down_rejected : check #{side_bcb} #{side_bcf} = false := by decide"

# 6. Missing and fabricated observations rejected in Lean
lean_checks << 'theorem missing_obs_rejected : agrees ⟨[], [⟨["Base"], "total"⟩], none⟩ = false := by decide'
lean_checks << 'theorem fabricated_ok_rejected : agrees ⟨[⟨"Gift", "total", .pub, .const 10⟩], [⟨["Base"], "total"⟩], some [.ok 10]⟩ = false := by decide'

proof = <<~LEAN
  import HierarchyMove
  open HierarchyMove

  #{lean_checks.join("\n")}
LEAN

DirectShop.replay(proof, true)
puts "Verified pull-up and push-down guards: 2 written moves, 3 CLI refusals with forced CRuby/Lean NoMethodError counterexamples, and 2 missing/fabricated rejections."
