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
end
