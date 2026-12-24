# frozen_string_literal: true

# Steep can freshen a type variable more than once (`T(1)(2)`), and each
# in-process recheck allocates new numbers (`T(4)(5)`). Calls#differences must
# alpha-normalize multi-numbered type variables without collapsing distinct ones.
require "test_helper"

class CallsDifferencesTest < Minitest::Test
  def test_recheck_with_doubly_numbered_type_variables_has_no_differences
    Dir.mktmpdir("tydy") do |dir|
      %w[lib sig].each { Dir.mkdir(File.join(dir, _1)) }
      File.write(File.join(dir, "Steepfile"), <<~RUBY)
        target :lib do
          check "lib"
          signature "sig"
        end
      RUBY
      File.write(File.join(dir, "lib/a.rb"), <<~RUBY)
        class A
          def fetch(name, *default, &block)
            default.empty?
            default.fetch(0)
          end
        end
      RUBY
      File.write(File.join(dir, "sig/a.rbs"), <<~RBS)
        class A
          def fetch: (Symbol) -> Integer
                   | [T] (Symbol, T default) -> (Integer | T)
                   | [T] (Symbol) { (Symbol) -> T } -> (Integer | T)
        end
      RBS

      first, second = 2.times.map { Tydy::SteepCalls.check(dir) }
      assert_equal [], first.differences(second, [])
    end
  end

  def test_alpha_normalization_preserves_distinct_type_variables_and_names
    calls = lambda do |receiver_type, return_type|
      Tydy::Calls.new({ "files" => [
        {
          "kind" => "ruby",
          "path" => "lib/a.rb",
          "status" => "typed",
          "calls" => [
            {
              "method_name" => "fetch",
              "start" => { "line" => 3, "column" => 4 },
              "kind" => "typed",
              "receiver_type" => receiver_type,
              "return_type" => return_type,
              "method_decls" => ["::A#fetch"]
            }
          ],
          "diagnostics" => []
        }
      ] })
    end

    assert_empty calls.call("Array[T(1)(2)]", "T(1)(2)").differences(calls.call("Array[T(4)(5)]", "T(4)(5)"), [])
    refute_empty calls.call("Array[T(1)(2)]", "T(1)(2)").differences(calls.call("Array[T(4)(5)]", "T(4)(6)"), [])
    refute_empty calls.call("Array[T(1)]", "T(1)").differences(calls.call("Array[U(1)]", "U(1)"), [])
  end

  # scarp prints a union's members in the order of the files.
  def test_the_order_of_a_unions_members_does_not_count
    same = ->(a, b) { Tydy::Calls.comparable(a) == Tydy::Calls.comparable(b) }
    assert same.("::Array[(::A | ::Array[(::B | nil)])]", "::Array[(::Array[(nil | ::B)] | ::A)]")
    assert same.("(T(1) | ::A | U(2))", "(U(9) | T(7) | ::A)")
    # The numbers go on from one run to the next, and may gain a digit.
    assert same.("[T(8), T(9)] () -> (::A | T(8) | T(9))", "[T(9), T(10)] () -> (::A | T(9) | T(10))")
    refute same.("[T(8), T(9)] () -> (T(8) | nil)", "[T(8), T(9)] () -> (T(9) | nil)")
    assert same.("^((::A | ::B)) -> (::C | ::D)", "^((::B | ::A)) -> (::D | ::C)")
    refute same.("^((::A | ::B)) -> (::C | ::D)", "^((::A | ::C)) -> (::B | ::D)")
    refute same.("((::A | ::B) & ::C)", "((::A | ::C) & ::B)")
    refute same.("(::A | ::B)", "(::A | ::B | nil)")
  end
end
