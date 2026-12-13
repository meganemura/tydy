# frozen_string_literal: true

# Type-aware screening for Performance/Count (`xs.select { ... }.count` ->
# `xs.count { ... }`): accepts typed Array#select -> Array#count with literal
# blocks free of break/next/redo/return, and rejects control-flow jumps,
# `&` block args, untyped arrays, and custom collections.
require "test_helper"

class CopPerformanceCountTest < Minitest::Test
  include FixtureProject

  def setup
    @copy = Dir.mktmpdir("tydy")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
    File.write(File.join(@copy, "lib/counts.rb"), <<~RUBY)
      class Bag
        def select(&block)
          self
        end

        def count
          42
        end
      end

      class Counts
        def safe(xs)
          xs.select { |x| x.positive? }.count
        end

        def with_break(xs)
          xs.select { |x| break [x] if x.zero?; x.positive? }.count
        end

        def with_amp(xs)
          xs.select(&:positive?).count
        end

        def custom(bag)
          bag.select { |x| x.positive? }.count
        end

        def untyped_arr(raw)
          raw.select { |x| x }.count
        end
      end
    RUBY
    File.write(File.join(@copy, "sig/counts.rbs"), <<~RBS)
      class Bag
        def select: () { (Integer) -> bool } -> Bag
        def count: () -> Integer
      end

      class Counts
        def safe: (Array[Integer] xs) -> Integer
        def with_break: (Array[Integer] xs) -> Integer
        def with_amp: (Array[Integer] xs) -> Integer
        def custom: (Bag bag) -> Integer
        def untyped_arr: (Array[untyped] raw) -> Integer
      end
    RBS
  end

  def test_screens_performance_count_and_rejects_break_amp_custom_and_untyped
    before = file("lib/counts.rb")
    status, rows, err = tydy("cop", "Performance/Count")
    assert_equal 0, status, "#{err}\n#{rows.inspect}"
    assert_equal before, file("lib/counts.rb")

    cands = kind(rows, "candidate")
    assert_equal 1, cands.size
    assert_equal "xs.select { |x| x.positive? }.count", cands.first["before"]
    assert_equal "xs.count { |x| x.positive? }", cands.first["after"]
    assert_equal "::Array#count", cands.first["after_decl"]
    assert_equal "::Integer", cands.first["after_type"]

    blockers = kind(rows, "blocker")
    assert_equal 4, blockers.size
    assert blockers.any? { _1["line"] == 17 && _1["reason"].include?("break") }
    assert blockers.any? { _1["line"] == 21 && _1["reason"].include?("& block") }
    assert blockers.any? { _1["line"] == 25 && _1["reason"].include?("::Bag#select") }
    assert blockers.any? { _1["line"] == 29 && _1["reason"].include?("untyped") }

    # Runtime equivalence on empty and mixed truthy/falsy arrays, plus break counterexample.
    [[], [nil, false, 1, 0, true]].each do |arr|
      assert_equal arr.select { |x| x }.count, arr.count { |x| x }
    end
    assert_equal 1, [1, 2, 3].select { break [:done] }.count
    assert_equal [:done], [1, 2, 3].count { break [:done] }
  end
end
