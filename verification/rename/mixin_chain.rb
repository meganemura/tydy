# frozen_string_literal: true

# Two includes and two prepends keep Ruby's later-mixin-first order
# across a rename. super(n) is part of that chain. super() is refused.
# A missing superclass method stays a NoMethodError on the caller.
require "fileutils"
require "json"
require "prism"
require "stringio"
require "tmpdir"
require_relative "../support/direct_shop"

NAMES = %w[Item Base Discount Extra Wrapper Shell].freeze

def scarp_command
  path = ENV["SCARP"] || ENV["TYDY_TEST_CHECKER"]
  return path if path && !path.empty? && File.executable?(path)
  begin
    require "scarp"
    return Scarp.executable if File.executable?(Scarp.executable)
  rescue LoadError
  end
  abort "set SCARP to the scarp binary"
end

def run_rename(source, signature, target, refusal: nil)
  Dir.mktmpdir("mixin-chain") do |dir|
    %w[lib sig].each { Dir.mkdir(File.join(dir, _1)) }
    FileUtils.cp(File.join(__dir__, "../../test/fixtures/shop/Steepfile"), dir)
    ruby_path = File.join(dir, "lib/shop.rb")
    rbs_path = File.join(dir, "sig/shop.rbs")
    File.write(ruby_path, source)
    File.write(rbs_path, signature)
    out = StringIO.new
    err = StringIO.new
    status = Tydy::CLI.new(out, err).run(["rename", target, "price_total", "--write", "--root", dir, "--checker", scarp_command])
    abort err.string unless err.string.empty?
    abort "tydy failed:\n#{out.string}" if status == 2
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
    actual_ruby
  end
end

def observe(source)
  mod = Module.new
  mod.module_eval(source)
  item = mod::Item.new
  ancestors = mod::Item.ancestors.filter_map do |anc|
    name = anc.name&.split("::")&.last
    name if NAMES.include?(name)
  end
  trace = []
  hook = TracePoint.new(:call) do |event|
    next unless event.self.equal?(item)
    owner = event.defined_class.name&.split("::")&.last
    trace << owner if NAMES.include?(owner)
  end
  begin
    value = hook.enable { mod::Cart.new.bill(item) }
    { ancestors: ancestors, ok: true, value: value, trace: trace, error: nil }
  rescue StandardError => error
    { ancestors: ancestors, ok: false, value: nil, trace: trace, error: error.class.name, message: error.message }
  end
end

def extract_op(expr)
  case expr
  when Prism::IntegerNode
    ".const #{expr.value}"
  when Prism::LocalVariableReadNode
    raise "only the measured argument n" unless expr.name == :n
    ".const 5"
  when Prism::CallNode
    arg = expr.arguments&.arguments&.first
    delta = case expr.name
            when :+ then arg.value.to_s
            when :- then "(-#{arg.value})"
            else raise "unsupported op #{expr.name}"
            end
    receiver = expr.receiver
    bare = receiver.is_a?(Prism::ForwardingSuperNode) || receiver.is_a?(Prism::SuperNode)
    raise "unsupported super #{expr.slice}" unless bare && arg.is_a?(Prism::IntegerNode)
    ".superAdd #{delta}"
  else
    raise "unsupported body #{expr.class}"
  end
end

def extract_model(source)
  parsed = Prism.parse(source)
  raise "parse failed" unless parsed.success?
  table = []
  prepended = []
  included = []
  parent = []
  called = nil
  parsed.value.statements.body.each do |node|
    next unless node.is_a?(Prism::ModuleNode) || node.is_a?(Prism::ClassNode)
    owner = node.name.to_s
    parent = [node.superclass.name.to_s] if node.is_a?(Prism::ClassNode) && owner == "Item" && node.superclass
    (node.body&.body || []).each do |member|
      if member.is_a?(Prism::DefNode)
        if owner == "Cart"
          called = member.body.body.first.name.to_s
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
  { chain: prepended.reverse + ["Item"] + included.reverse + parent, called: called, table: table }
end

def lean_side(source)
  model = extract_model(source)
  seen = observe(source)
  raise "chain #{model[:chain]} != #{seen[:ancestors]}" unless model[:chain] == seen[:ancestors]
  chain = "[#{model[:chain].map(&:inspect).join(", ")}]"
  table = "[#{model[:table].map { |entry| "⟨#{entry[:owner].inspect}, #{entry[:name].inspect}, #{entry[:op]}⟩" }.join(", ")}]"
  trace = "[#{seen[:trace].map(&:inspect).join(", ")}]"
  outcome = seen[:ok] ? ".ok #{seen[:value]} #{trace}" : ".noMethod #{trace}"
  ["⟨#{chain}, #{model[:called].inspect}, #{table}, some (#{outcome})⟩", seen]
end

INCLUDE = <<~RUBY
  module Discount
    def total(n)
      super(n) - 5
    end
  end
  module Extra
    def total(n)
      super(n) + 1
    end
  end
  class Base
    def total(n)
      n
    end
  end
  class Item < Base
    include Discount
    include Extra
    def total(n)
      super(n) + 10
    end
  end
  class Cart
    def bill(item)
      item.total(5)
    end
  end
RUBY
INCLUDE_RBS = <<~RBS
  module Discount : Base
    def total: (Integer) -> Integer
  end
  module Extra : Base
    def total: (Integer) -> Integer
  end
  class Base
    def total: (Integer) -> Integer
  end
  class Item < Base
    include Discount
    include Extra
    def total: (Integer) -> Integer
  end
  class Cart
    def bill: (Item) -> Integer
  end
RBS

PREPEND = <<~RUBY
  module Wrapper
    def total
      super + 1
    end
  end
  module Shell
    def total
      super + 2
    end
  end
  class Base
    def total
      100
    end
  end
  class Item < Base
    prepend Wrapper
    prepend Shell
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
PREPEND_RBS = <<~RBS
  module Wrapper : Base
    def total: () -> Integer
  end
  module Shell : Base
    def total: () -> Integer
  end
  class Base
    def total: () -> Integer
  end
  class Item < Base
    prepend Wrapper
    prepend Shell
    def total: () -> Integer
  end
  class Cart
    def bill: (Item) -> Integer
  end
RBS

MISSING = <<~RUBY
  class Base
  end
  class Item < Base
    def total
      super + 0
    end
  end
  class Cart
    def bill(item)
      item.total
    end
  end
RUBY
MISSING_RBS = <<~RBS
  class Base
  end
  class Item < Base
    def total: () -> Integer
  end
  class Cart
    def bill: (Item) -> Integer
  end
RBS

ZERO = <<~RUBY
  class Base
    def total(n)
      n
    end
  end
  class Item < Base
    def total(n)
      super()
    end
  end
  class Cart
    def bill(item)
      item.total(5)
    end
  end
RUBY
ZERO_RBS = <<~RBS
  class Base
    def total: (Integer) -> Integer
  end
  class Item < Base
    def total: (Integer) -> Integer
  end
  class Cart
    def bill: (Item) -> Integer
  end
RBS

written_include = run_rename(INCLUDE, INCLUDE_RBS, "Base#total")
include_before, seen_include = lean_side(INCLUDE)
include_after, seen_include_after = lean_side(written_include)
unless seen_include[:value] == 11 && seen_include[:trace] == %w[Item Extra Discount Base] && seen_include == seen_include_after
  abort "include chain #{seen_include} #{seen_include_after}"
end

written_prepend = run_rename(PREPEND, PREPEND_RBS, "Item#total")
prepend_before, seen_prepend = lean_side(PREPEND)
prepend_after, seen_prepend_after = lean_side(written_prepend)
unless seen_prepend[:value] == 113 && seen_prepend[:trace] == %w[Shell Wrapper Item Base] && seen_prepend == seen_prepend_after
  abort "prepend chain #{seen_prepend} #{seen_prepend_after}"
end

written_missing = run_rename(MISSING, MISSING_RBS, "Item#total")
missing_before, seen_missing = lean_side(MISSING)
missing_after, seen_missing_after = lean_side(written_missing)
unless !seen_missing[:ok] && seen_missing[:error] == "NoMethodError" &&
       seen_missing[:message].include?("super: no superclass method 'total'") &&
       seen_missing[:trace] == ["Item"] &&
       !seen_missing_after[:ok] && seen_missing_after[:error] == "NoMethodError" &&
       seen_missing_after[:message].include?("super: no superclass method 'price_total'") &&
       seen_missing_after[:trace] == ["Item"]
  abort "missing super #{seen_missing} #{seen_missing_after}"
end

zero_before = observe(ZERO)
run_rename(ZERO, ZERO_RBS, "Item#total", refusal: "could not resolve the call")
unless !zero_before[:ok] && zero_before[:error] == "ArgumentError" &&
       zero_before[:message].include?("given 0, expected 1") && zero_before[:trace] == ["Item"]
  abort "super() #{zero_before}"
end

proof = <<~LEAN
  import MixinSuper
  open MixinSuper

  example : ancestors [] "Item" ["Extra", "Discount"] ["Base"] =
      ["Item", "Extra", "Discount", "Base"] := by decide
  example : ancestors ["Shell", "Wrapper"] "Item" [] ["Base"] =
      ["Shell", "Wrapper", "Item", "Base"] := by decide
  theorem include_chain_accepted : check #{include_before} #{include_after} = true := by decide
  theorem prepend_chain_accepted : check #{prepend_before} #{prepend_after} = true := by decide
  theorem missing_super_accepted : check #{missing_before} #{missing_after} = true := by decide
LEAN
DirectShop.replay(proof, true)
puts "Verified two-mixin rename chains, a missing superclass method, and a refused super()."
