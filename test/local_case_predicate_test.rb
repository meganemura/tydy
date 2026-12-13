# frozen_string_literal: true

# The predicate of a case or case/in statement runs first and once before any
# branch, so inlining a single-use local into it preserves evaluation order.
# Reads inside when/in clauses or bodies stay refused.
require "test_helper"

class LocalCasePredicateTest < Minitest::Test
  include FixtureProject

  def setup
    @copy = Dir.mktmpdir("tydy")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
    File.write(File.join(@copy, "sig/beacon.rbs"), <<~RBS)
      class Beacon
        def shade: (Array[String] queue) -> Integer
      end
    RBS
  end

  def write(source)
    File.write(File.join(@copy, "lib/beacon.rb"), source)
  end

  def test_inlines_into_case_predicate_and_preserves_runtime_effects
    source = <<~RUBY
      class Beacon
        def shade(queue)
          tone = queue.shift
          case tone
          when "r" then 1
          when "g" then 2
          else 0
          end
        end
      end
    RUBY
    write(source)

    status, rows, = tydy("inline-local", "lib/beacon.rb:3", "--write")
    assert_equal 0, status, rows.inspect
    result = rows.last.fetch("result")
    assert_equal %w[written checked], result.values_at("verdict", "proof")
    assert_includes file("lib/beacon.rb"), "    case queue.shift\n"
    refute_includes file("lib/beacon.rb"), "tone ="

    mod = Module.new
    mod.module_eval(file("lib/beacon.rb"), "lib/beacon.rb", 1)
    [["r", 1], ["g", 2], ["b", 0]].each do |input, expected|
      q = [input, "tail"]
      assert_equal expected, mod::Beacon.new.shade(q)
      assert_equal ["tail"], q
    end
  end

  def test_refuses_inlining_into_when_clause_or_branch_body
    when_clause = <<~RUBY
      class Beacon
        def shade(queue)
          tone = queue.shift
          case
          when tone == "r" then 1
          else 0
          end
        end
      end
    RUBY
    write(when_clause)
    status, rows, = tydy("inline-local", "lib/beacon.rb:3", "--write")
    assert_equal 1, status, rows.inspect
    assert_equal when_clause, file("lib/beacon.rb")

    when_body = <<~RUBY
      class Beacon
        def shade(queue)
          tone = queue.shift
          case queue.size
          when 0 then tone ? 1 : 0
          else 0
          end
        end
      end
    RUBY
    write(when_body)
    status, rows, = tydy("inline-local", "lib/beacon.rb:3", "--write")
    assert_equal 1, status, rows.inspect
    assert_equal when_body, file("lib/beacon.rb")
  end
end
