# frozen_string_literal: true

# Verify rename dispatch preservation under include, prepend, and super
# using scarp, CRuby TracePoint observations, Prism extraction, and Lean.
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

def run_rename(source, signature, target, new_name, refusal: nil)
  Dir.mktmpdir("mixin-super") do |dir|
    %w[lib sig].each { Dir.mkdir(File.join(dir, _1)) }
    FileUtils.cp(File.join(__dir__, "../../test/fixtures/shop/Steepfile"), dir)
    ruby_path = File.join(dir, "lib/shop.rb")
    rbs_path = File.join(dir, "sig/shop.rbs")
    File.write(ruby_path, source)
    File.write(rbs_path, signature)
    out = StringIO.new
    err = StringIO.new
    status = Tydy::CLI.new(out, err).run(["rename", target, new_name, "--write", "--root", dir, "--checker", SCARP_BIN])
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
      unless status.zero? && result.values_at("verdict", "proof") == %w[written proven]
        abort "expected written/proven, got:\n#{out.string}"
      end
    end
    [actual_ruby, actual_rbs]
  end
end

# Independently observe CRuby ancestor order, return value, and exact super dispatch trace.
def observe_cruby(source)
  mod = Module.new
  mod.module_eval(source)
  item = mod::Item.new
  cart = mod::Cart.new
  ancestors = mod::Item.ancestors.filter_map do |anc|
    n = anc.name&.split("::")&.last
    n if %w[Item Base Discount Wrapper].include?(n)
  end
  trace = []
  hook = TracePoint.new(:call) do |tp|
    next unless tp.self.equal?(item)

    owner = tp.defined_class.name&.split("::")&.last
    trace << owner if %w[Item Base Discount Wrapper].include?(owner)
  end
  begin
    value = hook.enable { cart.bill(item) }
    { ancestors: ancestors, ok: true, value: value, trace: trace }
  rescue NoMethodError
    { ancestors: ancestors, ok: false, value: nil, trace: trace }
  end
end

# Independently extract ancestor chain, called method name, and method table from Prism AST.
def extract_op(expr)
  case expr
  when Prism::IntegerNode
    ".const #{expr.value}"
  when Prism::CallNode
    unless expr.receiver.is_a?(Prism::ForwardingSuperNode) && expr.arguments&.arguments&.size == 1 &&
           expr.arguments.arguments.first.is_a?(Prism::IntegerNode)
      abort "unsupported body expression: #{expr.slice}"
    end
    n = expr.arguments.arguments.first.value
    case expr.name
    when :+ then ".superAdd #{n}"
    when :- then ".superAdd (-#{n})"
    when :* then ".superMul #{n}"
    else abort "unsupported super op #{expr.name}"
    end
  else
    abort "unsupported body node #{expr.class}"
  end
end

def extract_model(source)
  parsed = Prism.parse(source)
  abort "parse failed" unless parsed.success?
  table = []
  prepended = []
  included = []
  parent = []
  called = nil

  parsed.value.statements.body.each do |node|
    case node
    when Prism::ModuleNode, Prism::ClassNode
      owner = node.name.to_s
      if node.is_a?(Prism::ClassNode) && owner == "Item" && node.superclass
        parent = [node.superclass.name.to_s]
      end
      (node.body&.body || []).each do |member|
        if member.is_a?(Prism::DefNode)
          if owner == "Cart" && member.name == :bill
            call = member.body.body.first
            called = call.name.to_s
          else
            table << { owner: owner, name: member.name.to_s, op: extract_op(member.body.body.first) }
          end
        elsif member.is_a?(Prism::CallNode) && owner == "Item" && member.receiver.nil?
          arg = member.arguments&.arguments&.first&.name&.to_s
          prepended << arg if member.name == :prepend && arg
          included << arg if member.name == :include && arg
        end
      end
    end
  end
  chain = prepended + ["Item"] + included + parent
  { chain: chain, called: called, table: table }
end

def lean_entry(e)
  "⟨#{e[:owner].inspect}, #{e[:name].inspect}, #{e[:op]}⟩"
end

def lean_outcome(obs)
  tr = "[#{obs[:trace].map(&:inspect).join(', ')}]"
  obs[:ok] ? ".ok #{obs[:value]} #{tr}" : ".noMethod #{tr}"
end

def lean_side(source)
  model = extract_model(source)
  obs = observe_cruby(source)
  abort "extracted chain #{model[:chain]} != CRuby ancestors #{obs[:ancestors]}" unless model[:chain] == obs[:ancestors]
  chain = "[#{model[:chain].map(&:inspect).join(', ')}]"
  table = "[#{model[:table].map { lean_entry(_1) }.join(', ')}]"
  side = "⟨#{chain}, #{model[:called].inspect}, #{table}, some (#{lean_outcome(obs)})⟩"
  [model, obs, side]
end

lean_checks = []

# 1. include + super fresh rename (written & proven)
rb_inc = <<~RUBY
  module Discount
    def total
      super - 5
    end
  end
  class Base
    def total
      100
    end
  end
  class Item < Base
    include Discount
    def total
      super + 10
    end
  end
  class Cart
    def bill(item)
      item.total
    end
  end
RUBY
rbs_inc = <<~RBS
  module Discount : Base
    def total: () -> Integer
  end
  class Base
    def total: () -> Integer
  end
  class Item < Base
    include Discount
    def total: () -> Integer
  end
  class Cart
    def bill: (Item) -> Integer
  end
RBS

written_inc, = run_rename(rb_inc, rbs_inc, "Base#total", "price_total")
_, ob_inc_b, side_inc_b = lean_side(rb_inc)
_, ob_inc_a, side_inc_a = lean_side(written_inc)
unless ob_inc_b[:value] == 105 && ob_inc_b[:trace] == %w[Item Discount Base] && ob_inc_b == ob_inc_a
  abort "include+super rename mismatch: before=#{ob_inc_b} after=#{ob_inc_a}"
end
lean_checks << "theorem include_super_accepted : check #{side_inc_b} #{side_inc_a} = true := by decide"

# Forced broken super: omit Discount#total from the rename
forced_inc_omit = written_inc.sub("module Discount\n  def price_total", "module Discount\n  def total")
_, ob_inc_f, side_inc_f = lean_side(forced_inc_omit)
unless ob_inc_f[:value] == 110 && ob_inc_f[:trace] == %w[Item Base]
  abort "expected omitted Discount to yield 110 / [Item, Base], got #{ob_inc_f}"
end
lean_checks << "theorem include_omitted_rejected : check #{side_inc_b} #{side_inc_f} = false := by decide"

# 2. prepend + super fresh rename (written & proven)
rb_pre = <<~RUBY
  module Wrapper
    def total
      super * 2
    end
  end
  class Base
    def total
      100
    end
  end
  class Item < Base
    prepend Wrapper
    def total
      super + 10
    end
  end
  class Cart
    def bill(item)
      item.total
    end
  end
RUBY
rbs_pre = <<~RBS
  module Wrapper : Base
    def total: () -> Integer
  end
  class Base
    def total: () -> Integer
  end
  class Item < Base
    prepend Wrapper
    def total: () -> Integer
  end
  class Cart
    def bill: (Item) -> Integer
  end
RBS

written_pre, = run_rename(rb_pre, rbs_pre, "Base#total", "price_total")
_, ob_pre_b, side_pre_b = lean_side(rb_pre)
_, ob_pre_a, side_pre_a = lean_side(written_pre)
unless ob_pre_b[:value] == 220 && ob_pre_b[:trace] == %w[Wrapper Item Base] && ob_pre_b == ob_pre_a
  abort "prepend+super rename mismatch: before=#{ob_pre_b} after=#{ob_pre_a}"
end
lean_checks << "theorem prepend_super_accepted : check #{side_pre_b} #{side_pre_a} = true := by decide"

# Forced broken prepend: omit Wrapper#total from the rename
forced_pre_omit = written_pre.sub("module Wrapper\n  def price_total", "module Wrapper\n  def total")
_, ob_pre_f, side_pre_f = lean_side(forced_pre_omit)
unless ob_pre_f[:value] == 110 && ob_pre_f[:trace] == %w[Item Base]
  abort "expected omitted Wrapper to yield 110 / [Item, Base], got #{ob_pre_f}"
end
lean_checks << "theorem prepend_omitted_rejected : check #{side_pre_b} #{side_pre_f} = false := by decide"

# 3. include collision: Discount already defines price_total (refused)
rb_inc_col = rb_inc.sub("  def total\n    super - 5\n  end", "  def price_total\n    0\n  end")
rbs_inc_col = rbs_inc.sub("  def total: () -> Integer", "  def price_total: () -> Integer")
run_rename(rb_inc_col, rbs_inc_col, "Base#total", "price_total", refusal: "already exists")

forced_inc_col = rb_inc_col.gsub("def total", "def price_total").sub("item.total", "item.price_total")
_, ob_ic_b, side_ic_b = lean_side(rb_inc_col)
_, ob_ic_f, side_ic_f = lean_side(forced_inc_col)
unless ob_ic_b[:value] == 110 && ob_ic_b[:trace] == %w[Item Base] &&
       ob_ic_f[:value] == 10 && ob_ic_f[:trace] == %w[Item Discount]
  abort "unexpected include collision traces: before=#{ob_ic_b} forced=#{ob_ic_f}"
end
lean_checks << "theorem include_collision_rejected : check #{side_ic_b} #{side_ic_f} = false := by decide"

# 4. prepend collision: Wrapper already defines price_total (refused)
rb_pre_col = rb_pre.sub("  def total\n    super * 2\n  end", "  def price_total\n    0\n  end")
rbs_pre_col = rbs_pre.sub("  def total: () -> Integer", "  def price_total: () -> Integer")
run_rename(rb_pre_col, rbs_pre_col, "Base#total", "price_total", refusal: "already exists")

forced_pre_col = rb_pre_col.gsub("def total", "def price_total").sub("item.total", "item.price_total")
_, ob_pc_b, side_pc_b = lean_side(rb_pre_col)
_, ob_pc_f, side_pc_f = lean_side(forced_pre_col)
unless ob_pc_b[:value] == 110 && ob_pc_b[:trace] == %w[Item Base] &&
       ob_pc_f[:value] == 0 && ob_pc_f[:trace] == %w[Wrapper]
  abort "unexpected prepend collision traces: before=#{ob_pc_b} forced=#{ob_pc_f}"
end
lean_checks << "theorem prepend_collision_rejected : check #{side_pc_b} #{side_pc_f} = false := by decide"

# 5. Missing and wrong-owner/shadowed witnesses rejected in Lean
model_pre = extract_model(rb_pre)
pre_chain = "[#{model_pre[:chain].map(&:inspect).join(', ')}]"
pre_table = "[#{model_pre[:table].map { lean_entry(_1) }.join(', ')}]"
lean_checks << "theorem missing_obs_rejected : agrees ⟨#{pre_chain}, \"total\", #{pre_table}, none⟩ = false := by decide"
lean_checks << "theorem wrong_owner_trace_rejected : agrees ⟨#{pre_chain}, \"total\", #{pre_table}, some (.ok 220 [\"Item\", \"Wrapper\", \"Base\"])⟩ = false := by decide"

proof = <<~LEAN
  import MixinSuper
  open MixinSuper

  #{lean_checks.join("\n")}
LEAN

DirectShop.replay(proof, true)
puts "Verified rename under include, prepend, and super: 2 written/proven chains, 2 refused collisions, 4 forced CRuby/Lean counterexamples, and 2 wrong-owner/missing witnesses."
