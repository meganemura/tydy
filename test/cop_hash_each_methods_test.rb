# frozen_string_literal: true

# Type-aware screening for Style/HashEachMethods: accepts typed Hash#each blocks
# where exactly one of |k, v| is used (rewriting to each_key / each_value), and
# rejects keys.each / values.each (snapshot & return-value mismatch), dynamic
# binding observation, untyped hashes, custom classes, and altered Hash.
require "test_helper"

class CopHashEachMethodsTest < Minitest::Test
  include FixtureProject

  def setup
    @copy = Dir.mktmpdir("tydy")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
    File.write(File.join(@copy, "lib/hashes.rb"), <<~RUBY)
      class Hashes
        def only_keys(h)
          out = [] #: Array[Symbol]
          h.each { |k, _v| out << k }
          out
        end

        def only_values(h)
          out = [] #: Array[Integer]
          h.each { |_k, v| out << v }
          out
        end

        def both_used(h)
          h.each { |k, v| [k, v] }
        end

        def keys_snapshot(h)
          h.keys.each { |k| k }
        end

        def values_snapshot(h)
          h.values.each { |v| v }
        end

        def observes_binding(h)
          h.each { |k, _v| binding; k }
        end

        def untyped_hash(h)
          h.each { |k, _v| k }
        end
      end
    RUBY
    File.write(File.join(@copy, "sig/hashes.rbs"), <<~RBS)
      class Hashes
        def only_keys: (Hash[Symbol, Integer] h) -> Array[Symbol]
        def only_values: (Hash[Symbol, Integer] h) -> Array[Integer]
        def both_used: (Hash[Symbol, Integer] h) -> Hash[Symbol, Integer]
        def keys_snapshot: (Hash[Symbol, Integer] h) -> Array[Symbol]
        def values_snapshot: (Hash[Symbol, Integer] h) -> Array[Integer]
        def observes_binding: (Hash[Symbol, Integer] h) -> Hash[Symbol, Integer]
        def untyped_hash: (Hash[Symbol, untyped] h) -> Hash[Symbol, untyped]
      end
    RBS
  end

  def test_screens_hash_each_methods_and_rejects_keys_values_binding_and_untyped
    before = file("lib/hashes.rb")
    status, rows, err = tydy("cop", "Style/HashEachMethods")
    assert_equal 0, status, "#{err}\n#{rows.inspect}"
    assert_equal before, file("lib/hashes.rb")

    cands = kind(rows, "candidate")
    assert_equal 2, cands.size
    assert_equal ["h.each { |k, _v|", "h.each { |_k, v|"], cands.map { _1["before"] }
    assert_equal ["h.each_key { |k|", "h.each_value { |v|"], cands.map { _1["after"] }
    assert_equal ["::Hash#each_key", "::Hash#each_value"], cands.map { _1["after_decl"] }

    blockers = kind(rows, "blocker")
    assert_equal 4, blockers.size
    assert blockers.any? { _1["line"] == 19 && _1["reason"].include?("keys.each") }
    assert blockers.any? { _1["line"] == 23 && _1["reason"].include?("values.each") }
    assert blockers.any? { _1["line"] == 27 && _1["reason"].include?("binding") }
    assert blockers.any? { _1["line"] == 31 && _1["reason"].include?("untyped") }

    # Runtime equivalence including array keys and break, plus keys.each counterexample.
    arr_keyed = { [1, 2] => 10, [3, 4] => 20 }
    k1 = []
    arr_keyed.each { |k, _v| k1 << k }
    k2 = []
    arr_keyed.each_key { |k| k2 << k }
    assert_equal k1, k2
    assert_equal(arr_keyed.each { |k, _v| break k }, arr_keyed.each_key { |k| break k })

    h = { x: 1 }
    assert_equal [:x], h.keys.each { |k| k }
    assert_equal({ x: 1 }, h.each_key { |k| k })
  end

  def test_allows_non_overriding_hash_subclass_and_rejects_overriding_subclass
    File.write(File.join(@copy, "lib/benign_hash.rb"), <<~RUBY)
      class BenignHash < Hash
        def tag
          "ok"
        end
      end
    RUBY
    File.write(File.join(@copy, "sig/benign_hash.rbs"), <<~RBS)
      class BenignHash < Hash[Symbol, Integer]
        def tag: () -> String
      end
    RBS

    status, rows, err = tydy("cop", "Style/HashEachMethods", "lib/hashes.rb:4")
    assert_equal 0, status, "#{err}\n#{rows.inspect}"
    assert_equal 1, kind(rows, "candidate").size
    assert_empty kind(rows, "blocker")

    File.write(File.join(@copy, "lib/custom_hash.rb"), <<~RUBY)
      class CustomHash < Hash
        def each
          self
        end
      end
    RUBY
    File.write(File.join(@copy, "sig/custom_hash.rbs"), <<~RBS)
      class CustomHash < Hash[Symbol, Integer]
        def each: () { (Symbol, Integer) -> void } -> self
      end
    RBS

    status, rows, _err = tydy("cop", "Style/HashEachMethods", "lib/hashes.rb:4")
    assert_equal 1, status
    assert_empty kind(rows, "candidate")
    assert kind(rows, "blocker").all? { _1["reason"].include?("subclasses ::Hash") }
  end
end
