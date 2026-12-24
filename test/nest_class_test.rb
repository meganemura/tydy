# frozen_string_literal: true

# A class put into a namespace below its own, and the tests that name it.
require "test_helper"

class NestClassTest < Minitest::Test
  include FixtureProject

  LIB = <<~CODE
    # frozen_string_literal: true
    # rbs_inline: enabled

    module Shop
      RATE = 2
      # Tax of a row.
      class Tax
        LOW = 1
        # @rbs other: Tax
        def self.of(other) = other.is_a?(Tax) ? RATE + LOW : 0 #: Integer
        class Band; end
      end
      class Bill
        def total = Tax.of(Shop::Tax.new) + ::Shop::Tax::LOW + [Tax::Band.new].size #: Integer
      end
    end
  CODE

  SIG = <<~CODE
    module Shop
      RATE: Integer
      # Tax of a row.
      class Tax
        LOW: Integer
        def self.of: (Tax other) -> Integer
        class Band
        end
      end
      class Bill
        def total: () -> Integer
        def tax: (?Shop::Tax::Band band) -> singleton(::Shop::Tax)
      end
    end
  CODE

  def plan(target: "Shop::Pricing::Tax", lib: LIB, sig: SIG, test: "p Shop::Bill.new.total, Shop::Tax::LOW\n", path: "lib/shop.rb", args: ["--write"])
    FileUtils.rm_rf(@copy) if @copy
    @copy = Dir.mktmpdir("nest")
    { "Steepfile" => original("Steepfile"), path => lib, "sig/shop.rbs" => sig, "test/shop_test.rb" => test }.each do |file, text|
      FileUtils.mkdir_p(File.dirname(File.join(@copy, file)))
      File.write(File.join(@copy, file), text)
    end
    tydy("class", "Shop::Tax", target, *args)
  end

  def run_test
    out, status = Open3.capture2e(RbConfig.ruby, "-r./lib/shop.rb", "test/shop_test.rb", chdir: @copy)
    assert status.success?, out
    out
  end

  def reasons(rows) = kind(rows, "blocker").map { _1["reason"] }

  def test_the_body_keeps_its_nesting_and_each_reference_takes_the_namespace
    status, rows, = plan
    assert_equal 0, status, rows.inspect
    assert_equal "checked", kind(rows, "result").first["proof"]
    assert_equal <<~CODE, file("lib/shop.rb")
      # frozen_string_literal: true
      # rbs_inline: enabled

      module Shop
        RATE = 2
        module Pricing; end

        # Tax of a row.
        class Pricing::Tax
          LOW = 1
          # @rbs other: Pricing::Tax
          def self.of(other) = other.is_a?(Pricing::Tax) ? RATE + LOW : 0 #: Integer
          class Band; end
        end
        class Bill
          def total = Pricing::Tax.of(Shop::Pricing::Tax.new) + ::Shop::Pricing::Tax::LOW + [Pricing::Tax::Band.new].size #: Integer
        end
      end
    CODE
    assert_equal <<~CODE, file("sig/shop.rbs")
      module Shop
        RATE: Integer
        module Pricing
        end

        # Tax of a row.
        class Pricing::Tax
          LOW: Integer
          def self.of: (Pricing::Tax other) -> Integer
          class Band
          end
        end
        class Bill
          def total: () -> Integer
          def tax: (?Shop::Pricing::Tax::Band band) -> singleton(::Shop::Pricing::Tax)
        end
      end
    CODE
    after = run_test
    File.write(File.join(@copy, "lib/shop.rb"), LIB)
    File.write(File.join(@copy, "test/shop_test.rb"), "p Shop::Bill.new.total, Shop::Tax::LOW\n")
    assert_equal run_test, after
  end

  def test_two_namespaces_and_a_class_written_with_its_path
    lib = "module Shop; end\nclass Shop::Tax\n  def self.of = 1\nend\n"
    sig = "module Shop\nend\nclass Shop::Tax\n  def self.of: () -> Integer\nend\n"
    status, rows, = plan(target: "Shop::Pricing::Rows::Tax", lib: lib, sig: sig, test: "p Shop::Tax.of\n")
    assert_equal 0, status, rows.inspect
    assert_equal <<~CODE, file("lib/shop.rb")
      module Shop; end
      module Shop::Pricing; end
      module Shop::Pricing::Rows; end

      class Shop::Pricing::Rows::Tax
        def self.of = 1
      end
    CODE
    assert_equal "1\n", run_test
  end

  def test_a_module_that_is_there_already
    lib = LIB.sub("  class Bill", "  module Pricing\n    def self.base = Tax::LOW #: Integer\n  end\n  class Bill")
    sig = SIG.sub("  class Bill", "  module Pricing\n    def self.base: () -> Integer\n  end\n  class Bill")
    status, rows, = plan(lib: lib, sig: sig, test: "p Shop::Pricing.base\n")
    assert_equal 0, status, rows.inspect
    refute_includes file("sig/shop.rbs"), "module Pricing\n  end"
    assert_includes file("lib/shop.rb"), "def self.base = Pricing::Tax::LOW"
    assert_equal "1\n", run_test
  end

  def test_another_constant_with_the_namespace_s_name_makes_bare_names_full
    extra = "  module Pricing\n  end\n  class Bill\n    module Pricing\n    end"
    status, rows, = plan(lib: LIB.sub("  class Bill", extra), sig: SIG.sub("  class Bill", extra))
    assert_equal 0, status, rows.inspect
    assert_includes file("lib/shop.rb"), "def total = ::Shop::Pricing::Tax.of(Shop::Pricing::Tax.new)"
    assert_includes file("lib/shop.rb"), "  class Pricing::Tax\n"
    assert_equal "5\n1\n", run_test
  end

  def test_a_new_namespace_whose_name_a_nested_class_has
    status, rows, = plan(lib: LIB.sub("def total = ", "Pricing = 7 #: Integer\n    def total = Pricing * 0 + "),
      sig: SIG.sub("def total", "Pricing: Integer\n    def total"), test: "p Shop::Bill.new.total, Shop::Tax::LOW\n")
    assert_equal 0, status, rows.inspect
    assert_includes file("lib/shop.rb"), "Pricing * 0 + ::Shop::Pricing::Tax.of(Shop::Pricing::Tax.new)"
    assert_includes file("lib/shop.rb"), "other.is_a?(Pricing::Tax)"
    assert_equal "5\n1\n", run_test
    # An inherited constant comes after the bodies around the name.
    more = "  class Memo < Bill\n    def rate = Pricing #: Integer\n  end\nend\n"
    status, rows, = plan(lib: LIB.sub("def total = ", "Pricing = 7 #: Integer\n    def total = ").sub(/end\n\z/, more),
      sig: SIG.sub("def total", "Pricing: Integer\n    def total").sub(/end\n\z/, "  class Memo < Bill\n    def rate: () -> Integer\n  end\nend\n"))
    assert_equal 1, status, rows.inspect
    assert_equal ["Pricing is a constant already"], reasons(rows)
  end

  def test_what_refuses
    { { target: "Store::Tax" } => /is not Tax in a namespace below ::Shop/,
      { target: "Shop::Pricing::Vat" } => /is not Tax in a namespace below ::Shop/,
      { target: "Shop::Bill::Tax" } => /::Shop::Bill is a class/,
      { target: "Shop::RATE::Tax" } => /::Shop::RATE is not a module/,
      { target: "Shop::Time::Tax" } => /Time is a constant already/,
      { test: "module Pricing; end\n" } => /Pricing is a constant already/,
      { lib: LIB.sub("  class Bill", "  private_constant :Tax\n  class Bill").gsub(/Shop::Tax/, "Tax").gsub("::Tax::LOW", "Tax::LOW"), test: "" } => /private_constant names Tax by a literal/,
      { path: "lib/shop/tax.rb" } => %r{lib/shop/tax.rb is named after Tax, and an autoloader finds ::Shop::Pricing::Tax in lib/shop/pricing},
      { test: "p Object.const_get(\"Shop::Tax\")\n" } => /Tax in a file the type checker did not read/,
      { lib: LIB.sub("RATE = 2", "RATE = Object.const_get(\"Shop::Tax\") ? 2 : 2") } => /const_get names Tax by a literal/ }.each do |given, reason|
      status, rows, = plan(**given)
      assert_equal 1, status, given.inspect + rows.inspect
      assert_match reason, reasons(rows).join("\n")
    end
  end

  def test_a_name_that_the_new_class_would_hide_refuses
    lib = LIB.sub("module Shop\n", "class Tax; end\nmodule Shop\n  module Pricing\n    def self.top = ::Tax\n  end\n")
    lib = lib.sub("\nmodule Shop\n  module", "\nmodule Shop::Pricing\n  def self.other = Tax #: untyped\nend\nmodule Shop\n  module").sub("class Tax; end\n", "class Tax; end\nmodule Shop; module Pricing; end; end\n")
    sig = "class Tax\nend\n" + SIG.sub("  class Bill", "  module Pricing\n    def self.top: () -> untyped\n    def self.other: () -> untyped\n  end\n  class Bill")
    status, rows, = plan(lib: lib, sig: sig)
    assert_equal 1, status, rows.inspect
    assert_includes reasons(rows).join, "Tax is ::Tax here, and ::Shop::Pricing::Tax may come before it"
  end

  def test_a_test_the_checker_does_not_read_follows_a_rename
    test = "module Shop\n  p Tax::LOW\nend\nRows = Shop::Tax\np Rows::LOW # Tax\n"
    status, rows, = plan(target: "Vat", test: test)
    assert_equal 0, status, rows.inspect
    assert_equal test.sub("p Tax", "p Vat").sub("Shop::Tax", "Shop::Vat"), file("test/shop_test.rb")
    assert_equal "1\n1\n", run_test
    ["class Tax; end\n", "Tax = Shop::Tax\n", "p shop::Tax\n", "p :Tax\n"].each do |script|
      status, rows, = plan(target: "Vat", test: script)
      assert_equal 1, status, script
      assert_equal ["Tax in a file the type checker did not read"], reasons(rows).uniq
    end
  end
end
