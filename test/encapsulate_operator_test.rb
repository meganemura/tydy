# frozen_string_literal: true

# Replacing `@ivar` with `ivar` before a spaced binary operator such as `<<`,
# `**`, or `&&` keeps the binary call, while unspaced prefix forms like `+x`,
# `**x`, or `<<EOF` would parse as a call with an argument and must refuse.
require "test_helper"

class EncapsulateOperatorTest < Minitest::Test
  include FixtureProject

  def setup
    @copy = Dir.mktmpdir("tydy")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
    File.write(File.join(@copy, "lib/basket.rb"), <<~RUBY)
      class Basket
        def initialize
          @codes = []
        end

        def record(code)
          @codes << code
          @codes.size
        end
      end
    RUBY
    File.write(File.join(@copy, "sig/basket.rbs"), <<~RBS)
      class Basket
        @codes: Array[String]
        def initialize: () -> void
        def record: (String) -> Integer
      end
    RBS
  end

  def test_encapsulates_spaced_shovel_operator
    status, rows, err = tydy("encapsulate", "Basket", "@codes", "--write")
    assert_equal 0, status, "#{err}\n#{rows.inspect}"
    assert_equal %w[written checked], rows.last.fetch("result").values_at("verdict", "proof")
    assert_includes file("lib/basket.rb"), "codes << code"
    assert_includes file("lib/basket.rb"), "codes.size"
    assert_includes file("lib/basket.rb"), "def codes\n    @codes\n  end"
    assert_includes file("sig/basket.rbs"), "private def codes: () -> ::Array[::String]"

    mod = Module.new
    mod.module_eval(file("lib/basket.rb"), "lib/basket.rb", 1)
    box = mod::Basket.new
    assert_equal 1, box.record("a")
    assert_equal 2, box.record("b")
  end

  def test_encapsulates_spaced_power_and_and_operators
    File.write(File.join(@copy, "lib/calc.rb"), <<~RUBY)
      class Calc
        def initialize(base)
          @base = base
        end

        def check
          @base ** 2
          @base && true
        end
      end
    RUBY
    File.write(File.join(@copy, "sig/calc.rbs"), <<~RBS)
      class Calc
        @base: Integer
        def initialize: (Integer) -> void
        def check: () -> bool
      end
    RBS

    status, rows, err = tydy("encapsulate", "Calc", "@base", "--write")
    assert_equal 0, status, "#{err}\n#{rows.inspect}"
    assert_equal %w[written checked], rows.last.fetch("result").values_at("verdict", "proof")
    assert_includes file("lib/calc.rb"), "base ** 2"
    assert_includes file("lib/calc.rb"), "base && true"
  end

  def test_still_refuses_unspaced_prefix_operators
    File.write(File.join(@copy, "lib/calc.rb"), <<~RUBY)
      class Calc
        def initialize(base)
          @base = base
        end

        def add(other)
          @base +other
        end
      end
    RUBY
    File.write(File.join(@copy, "sig/calc.rbs"), <<~RBS)
      class Calc
        @base: Integer
        def initialize: (Integer) -> void
        def add: (Integer) -> Integer
      end
    RBS

    status, rows, _err = tydy("encapsulate", "Calc", "@base")
    assert_equal 1, status
    assert_equal "refused", rows.last.dig("result", "verdict")
    assert_match(/would read as a call with an argument/, rows.find { _1["blocker"] }.dig("blocker", "reason"))
  end
end
