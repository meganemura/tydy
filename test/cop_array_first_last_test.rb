# frozen_string_literal: true

# Type-aware screening for Style/ArrayFirstLast: accepts typed Array#[] with
# 0 or -1 when post-edit checks preserve types and diagnostics, and rejects
# Hash/String/MatchData, tuples, untyped arrays, assignments, and Array subclasses.
require "test_helper"

class CopArrayFirstLastTest < Minitest::Test
  include FixtureProject

  def setup
    @copy = Dir.mktmpdir("tydy")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
    File.write(File.join(@copy, "lib/sample.rb"), <<~RUBY)
      class Sample
        def heads(items)
          [items[0], items[-1]]
        end

        def lookup(map, text)
          [map[0], text[0]]
        end

        def tuple_first(pair)
          pair[0]
        end

        def untyped_first(raw)
          raw[0]
        end

        def assign_first(items)
          items[0] = "x"
        end
      end
    RUBY
    File.write(File.join(@copy, "sig/sample.rbs"), <<~RBS)
      class Sample
        def heads: (Array[String] items) -> Array[String?]
        def lookup: (Hash[Integer, String] map, String text) -> Array[String?]
        def tuple_first: ([Integer, String] pair) -> Integer
        def untyped_first: (Array[untyped] raw) -> untyped
        def assign_first: (Array[String] items) -> String
      end
    RBS
  end

  def test_screens_array_first_last_candidates_and_rejects_unsafe_sites
    before = file("lib/sample.rb")
    status, rows, err = tydy("cop", "Style/ArrayFirstLast")
    assert_equal 0, status, "#{err}\n#{rows.inspect}"
    assert_equal before, file("lib/sample.rb")

    cands = kind(rows, "candidate")
    assert_equal 2, cands.size
    assert_equal ["items[0]", "items[-1]"], cands.map { _1["before"] }
    assert_equal ["items.first", "items.last"], cands.map { _1["after"] }
    assert_equal ["::Array#first", "::Array#last"], cands.map { _1["after_decl"] }
    assert_equal [3, 3], cands.map { _1["line"] }
    refute_empty cands.first["assumptions"]

    blockers = kind(rows, "blocker")
    assert_equal 4, blockers.size
    assert blockers.any? { _1["line"] == 7 && _1["reason"].include?("::Hash#[]") }
    assert blockers.any? { _1["line"] == 7 && _1["reason"].include?("::String#[]") }
    assert blockers.any? { _1["line"] == 11 && _1["reason"].include?("tuple") }
    assert blockers.any? { _1["line"] == 15 && _1["reason"].include?("untyped") }

    # Runtime equivalence on empty, single-element, and multi-element arrays.
    [[], ["a"], ["a", "b"]].each do |arr|
      assert_equal [arr[0], arr[-1]], [arr.first, arr.last]
    end
  end

  def test_rejects_when_project_subclasses_array
    File.write(File.join(@copy, "lib/custom.rb"), <<~RUBY)
      class CustomArray < Array
        def first
          "override"
        end
      end
    RUBY
    File.write(File.join(@copy, "sig/custom.rbs"), <<~RBS)
      class CustomArray < Array[String]
        def first: () -> String
      end
    RBS

    status, rows, _err = tydy("cop", "Style/ArrayFirstLast", "lib/sample.rb:3")
    assert_equal 1, status
    assert_empty kind(rows, "candidate")
    assert kind(rows, "blocker").all? { _1["reason"].include?("subclasses ::Array") }
  end

  def test_allows_array_subclass_that_does_not_override_target_methods
    File.write(File.join(@copy, "lib/benign.rb"), <<~RUBY)
      class BenignArray < Array
        def tag
          "ok"
        end
      end
    RUBY
    File.write(File.join(@copy, "sig/benign.rbs"), <<~RBS)
      class BenignArray < Array[String]
        def tag: () -> String
      end
    RBS

    status, rows, err = tydy("cop", "Style/ArrayFirstLast", "lib/sample.rb:3")
    assert_equal 0, status, "#{err}\n#{rows.inspect}"
    assert_equal 2, kind(rows, "candidate").size
    assert_empty kind(rows, "blocker")
  end

  def test_filters_by_file_and_line_and_writes_verified_candidates
    status, rows, err = tydy("cop", "Style/ArrayFirstLast", "lib/sample.rb:3")
    assert_equal 0, status, "#{err}\n#{rows.inspect}"
    assert_equal 2, kind(rows, "candidate").size
    assert_empty kind(rows, "blocker")

    status, rows, err = tydy("cop", "Style/ArrayFirstLast", "lib/sample.rb:3", "--write")
    assert_equal 0, status, "#{err}\n#{rows.inspect}"
    result = kind(rows, "result").first
    assert_equal "written", result["verdict"]
    assert_equal "checked", result["proof"]
    assert_equal 2, result["writes"]
    assert_includes file("lib/sample.rb"), "[items.first, items.last]"

    status, _rows, err = tydy("cop", "Style/ArrayFirstLast", "--write", "--calls", "calls.json")
    assert_equal 2, status
    assert_includes err, "omit --calls"
  end
end
