# frozen_string_literal: true

# Type-aware screening for Style/NumericPredicate: accepts ::Integer comparisons
# against literal 0 (`> 0`, `< 0`, `== 0`) and rejects nilable, untyped, Float,
# custom Numeric, `!= 0`, and Integer reopenings/refinements.
require "test_helper"

class CopNumericPredicateTest < Minitest::Test
  include FixtureProject

  def setup
    @copy = Dir.mktmpdir("tydy")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
    File.write(File.join(@copy, "lib/nums.rb"), <<~RUBY)
      class CustomNum
        def ==(other)
          false
        end
      end

      class Nums
        def check(line, column, maybe, raw, flt, custom)
          a = line > 0 && column > 0
          b = -line < 0
          c = line == 0
          d = line != 0
          e = maybe == 0
          f = raw > 0
          g = flt > 0
          h = custom == 0
          [a, b, c, d, e, f, g, h]
        end
      end
    RUBY
    File.write(File.join(@copy, "sig/nums.rbs"), <<~RBS)
      class CustomNum
        def ==: (untyped other) -> bool
      end

      class Nums
        def check: (Integer line, Integer column, Integer? maybe, untyped raw, Float flt, CustomNum custom) -> Array[bool]
      end
    RBS
  end

  def test_screens_integer_zero_comparisons_and_rejects_unsafe_sites
    before = file("lib/nums.rb")
    status, rows, err = tydy("cop", "Style/NumericPredicate")
    assert_equal 0, status, "#{err}\n#{rows.inspect}"
    assert_equal before, file("lib/nums.rb")

    cands = kind(rows, "candidate")
    assert_equal 4, cands.size
    assert_equal ["line > 0", "column > 0", "-line < 0", "line == 0"], cands.map { _1["before"] }
    assert_equal ["line.positive?", "column.positive?", "(-line).negative?", "line.zero?"], cands.map { _1["after"] }
    assert_equal ["::Integer#positive?", "::Integer#positive?", "::Integer#negative?", "::Integer#zero?"], cands.map { _1["after_decl"] }
    assert cands.all? { _1["after_type"] == "bool" }

    blockers = kind(rows, "blocker")
    assert_equal 4, blockers.size
    assert blockers.any? { _1["line"] == 13 && _1["reason"].include?("not ::Integer") }
    assert blockers.any? { _1["line"] == 14 && _1["reason"].include?("untyped") }
    assert blockers.any? { _1["line"] == 15 && _1["reason"].include?("Float") }
    assert blockers.any? { _1["line"] == 16 && _1["reason"].include?("CustomNum") }

    # Runtime equivalence across negative, zero, large integer, and side-effecting receiver.
    [-10**30, -1, 0, 1, 10**30].each do |n|
      assert_equal(n > 0, n.positive?)
      assert_equal(n < 0, n.negative?)
      assert_equal(n == 0, n.zero?)
    end
    calls = 0
    val = -> { calls += 1; 5 }
    assert_equal(val.call > 0, val.call.positive?)
    assert_equal 2, calls
  end

  def test_rejects_when_project_reopens_integer
    File.write(File.join(@copy, "lib/patch.rb"), "class Integer\n  def positive? = false\nend\n")
    File.write(File.join(@copy, "sig/patch.rbs"), "class Integer\n  def positive?: () -> bool\nend\n")

    status, rows, _err = tydy("cop", "Style/NumericPredicate", "lib/nums.rb:9")
    assert_equal 1, status
    assert_empty kind(rows, "candidate")
    assert kind(rows, "blocker").all? { _1["reason"].include?("reopens Integer") }
  end
end
