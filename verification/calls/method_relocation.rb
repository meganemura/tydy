# frozen_string_literal: true

# Verify move, static, instance, and extract-module with scarp (and Steep for
# instance), CRuby observations, forced counterexamples, and Lean.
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

def run_cli(files, command, checker: SCARP_BIN, refusal: nil)
  Dir.mktmpdir("method-relocation") do |dir|
    FileUtils.cp(File.join(__dir__, "../../test/fixtures/shop/Steepfile"), dir)
    files.each do |rel, content|
      full = File.join(dir, rel)
      FileUtils.mkdir_p(File.dirname(full))
      File.write(full, content)
    end
    out = StringIO.new
    err = StringIO.new
    args = [*command, "--write", "--root", dir]
    args.concat(["--checker", checker]) if checker
    status = Tydy::CLI.new(out, err).run(args)
    abort "tydy failed:\n#{out.string}\n#{err.string}" if status == 2
    result = JSON.parse(out.string.lines.last).fetch("result")
    actual = Dir.glob("**/*.{rb,rbs}", base: dir).sort.to_h { [_1, File.read(File.join(dir, _1))] }
    if refusal
      unless status == 1 && result["verdict"] == "refused" && out.string.include?(refusal)
        abort "expected refusal #{refusal.inspect}, got:\n#{out.string}"
      end
      abort "refusal modified files" unless actual == files
    else
      unless status.zero? && result.values_at("verdict", "proof") == %w[written checked]
        abort "expected written/checked, got:\n#{out.string}"
      end
    end
    actual
  end
end

def eval_in_dir(files, expr)
  Dir.mktmpdir("method-relocation-run") do |dir|
    files.each do |rel, content|
      full = File.join(dir, rel)
      FileUtils.mkdir_p(File.dirname(full))
      File.write(full, content)
    end
    script = "#{files.keys.grep(/\Alib\/.*\.rb\z/).sort.map { "require_relative #{_1.inspect}" }.join("\n")}\nputs((#{expr}).inspect)\n"
    out, err, status = Open3.capture3("ruby", "-e", script, chdir: dir)
    status.success? ? out.strip : "ERROR:#{err.lines.first.to_s.strip}"
  end
end

cases = []

# 1. move: passing move + refused move reading owner's @ivar
move_files = {
  "lib/sample.rb" => <<~RUBY,
    class Cart
      attr_reader :size
      def initialize(size)
        @size = size
      end
    end

    class Shelf
      def width(cart, gap)
        cart.size * gap
      end

      def summary(cart)
        width(cart, 3)
      end
    end
  RUBY
  "sig/sample.rbs" => <<~RBS
    class Cart
      attr_reader size: Integer
      def initialize: (Integer size) -> void
    end

    class Shelf
      def width: (Cart cart, Integer gap) -> Integer
      def summary: (Cart cart) -> Integer
    end
  RBS
}
move_after = run_cli(move_files, ["move", "Shelf#width", "cart"])
abort "expected cart.width(3)" unless move_after.fetch("lib/sample.rb").include?("cart.width(3)")
m_before = eval_in_dir(move_files, "Shelf.new.summary(Cart.new(4))")
m_after = eval_in_dir(move_after, "Shelf.new.summary(Cart.new(4))")
abort "move diverged: #{m_before} vs #{m_after}" unless m_before == m_after
cases << { cmd: ".move", written: true, before: m_before, after: m_after }

move_bad_files = {
  "lib/sample.rb" => <<~RUBY,
    class Cart
      attr_reader :size
      def initialize(size)
        @size = size
      end
    end

    class Shelf
      def initialize(pad)
        @pad = pad
      end

      def width(cart, gap)
        @pad + cart.size * gap
      end
    end
  RUBY
  "sig/sample.rbs" => <<~RBS
    class Cart
      attr_reader size: Integer
      def initialize: (Integer size) -> void
    end

    class Shelf
      @pad: Integer
      def initialize: (Integer pad) -> void
      def width: (Cart cart, Integer gap) -> Integer
    end
  RBS
}
run_cli(move_bad_files, ["move", "Shelf#width", "cart"], refusal: "@pad")
move_forced = move_bad_files.merge("lib/sample.rb" => <<~RUBY)
  class Cart
    attr_reader :size
    def initialize(size)
      @size = size
    end

    def width(gap)
      @pad + size * gap
    end
  end

  class Shelf
    def initialize(pad)
      @pad = pad
    end
  end
RUBY
mb_before = eval_in_dir(move_bad_files, "Shelf.new(5).width(Cart.new(4), 3)")
mb_after = eval_in_dir(move_forced, "Cart.new(4).width(3)")
abort "expected move ivar divergence" if mb_before == mb_after
cases << { cmd: ".move", written: false, before: mb_before, after: mb_after }

# 2. static: passing static + refused static reading @factor
static_files = {
  "lib/sample.rb" => <<~RUBY,
    class Calc
      def double(n)
        n * 2
      end

      def use(n)
        double(n) + 1
      end
    end
  RUBY
  "sig/sample.rbs" => <<~RBS
    class Calc
      def double: (Integer n) -> Integer
      def use: (Integer n) -> Integer
    end
  RBS
}
static_after = run_cli(static_files, ["static", "Calc#double"])
abort "expected def self.double" unless static_after.fetch("lib/sample.rb").include?("def self.double")
s_before = eval_in_dir(static_files, "Calc.new.use(7)")
s_after = eval_in_dir(static_after, "Calc.new.use(7)")
abort "static diverged: #{s_before} vs #{s_after}" unless s_before == s_after
cases << { cmd: ".static", written: true, before: s_before, after: s_after }

static_bad_files = {
  "lib/sample.rb" => <<~RUBY,
    class Calc
      def initialize(factor)
        @factor = factor
      end

      def scale(n)
        n * @factor
      end
    end
  RUBY
  "sig/sample.rbs" => <<~RBS
    class Calc
      @factor: Integer
      def initialize: (Integer factor) -> void
      def scale: (Integer n) -> Integer
    end
  RBS
}
run_cli(static_bad_files, ["static", "Calc#scale"], refusal: "@factor")
static_forced = static_bad_files.merge("lib/sample.rb" => static_bad_files.fetch("lib/sample.rb").sub("def scale", "def self.scale"))
sb_before = eval_in_dir(static_bad_files, "Calc.new(3).scale(7)")
sb_after = eval_in_dir(static_forced, "Calc.scale(7)")
abort "expected static ivar divergence" if sb_before == sb_after
cases << { cmd: ".static", written: false, before: sb_before, after: sb_after }

# 3. instance: passing instance (uses Steep as CLI requires)
inst_files = {
  "lib/money.rb" => <<~RUBY,
    class Money
      def initialize(amount)
        @amount = amount
      end

      def amount
        @amount
      end

      def self.price_tag(money, unit)
        money.amount.to_s + " " + unit
      end
    end

    class Billing
      def label(money)
        Money.price_tag(money, "yen")
      end
    end
  RUBY
  "sig/money.rbs" => <<~RBS
    class Money
      @amount: Integer
      def initialize: (Integer) -> void
      def amount: () -> Integer
      def self.price_tag: (Money money, String unit) -> String
    end

    class Billing
      def label: (Money) -> String
    end
  RBS
}
inst_after = run_cli(inst_files, ["instance", "Money.price_tag", "money"], checker: nil)
abort "expected money.price_tag" unless inst_after.fetch("lib/money.rb").include?('money.price_tag("yen")')
i_before = eval_in_dir(inst_files, "Billing.new.label(Money.new(42))")
i_after = eval_in_dir(inst_after, "Billing.new.label(Money.new(42))")
abort "instance diverged: #{i_before} vs #{i_after}" unless i_before == i_after
cases << { cmd: ".instance", written: true, before: i_before, after: i_after }

# 4. extract-module: passing extract-module into Formatting
mod_files = {
  "lib/invoice.rb" => <<~RUBY,
    class Invoice
      attr_reader :total
      def initialize(total)
        @total = total
      end

      def label
        "total: \#{total}"
      end
    end
  RUBY
  "sig/invoice.rbs" => <<~RBS
    class Invoice
      attr_reader total: Integer
      def initialize: (Integer total) -> void
      def label: () -> String
    end
  RBS
}
mod_after = run_cli(mod_files, ["extract-module", "Invoice", "Formatting", "label"])
abort "expected include Formatting" unless mod_after.fetch("lib/invoice.rb").include?("include Formatting")
mod_before_obs = eval_in_dir(mod_files, "Invoice.new(99).label")
mod_after_obs = eval_in_dir(mod_after, "Invoice.new(99).label")
abort "extract-module diverged: #{mod_before_obs} vs #{mod_after_obs}" unless mod_before_obs == mod_after_obs
cases << { cmd: ".extractModule", written: true, before: mod_before_obs, after: mod_after_obs }

lean_lines = ["import MethodRelocation", "open MethodRelocation", "", "set_option maxRecDepth 8000", ""]
cases.each_with_index do |c, i|
  lean_lines << "example : valid { command := #{c[:cmd]}, written := #{c[:written]}, beforeObserved := some #{c[:before].inspect}, afterObserved := some #{c[:after].inspect} } = true := by decide -- case #{i + 1}"
end
lean_lines << "example : valid { command := .move, written := true, beforeObserved := some \"17\", afterObserved := none } = false := by decide"
lean_lines << "example : valid { command := .static, written := true, beforeObserved := some \"21\", afterObserved := some \"ERROR\" } = false := by decide"

lean_dir = File.expand_path("../lean", __dir__)
Dir.mktmpdir("method-relocation-lean") do |tmp|
  cert = File.join(tmp, "MethodRelocationCert.lean")
  File.write(cert, lean_lines.join("\n") + "\n")
  out, err, status = Open3.capture3("lake", "env", "lean", "-DwarningAsError=true", cert, chdir: lean_dir)
  abort "Lean certificate failed:\n#{out}\n#{err}" unless status.success?
end

puts "method_relocation: #{cases.size} cases verified (4 written, 2 refused + CRuby counterexamples, Lean certified)"
