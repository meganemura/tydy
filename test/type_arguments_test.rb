# frozen_string_literal: true

# A type argument can change even when the call returns nil either way.
require "test_helper"

class TypeArgumentsTest < Minitest::Test
  include FixtureProject

  def setup
    @copy = Dir.mktmpdir("type-args")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
  end

  def check(args, expected, command = %w[inline-type Lib::tea], union: false)
    body = <<~CODE
      # rbs_inline: enabled
      # @rbs use Other::*
      module Lib
        class Kept
          def pick = nil
          def value
            "literal # $ tea"
            pick() # $ #{args}
          end
        end
      end
    CODE
    sig = <<~RBS
      type tea = Integer
      module Other
        type tea = Symbol
      end
      module Lib
        type tea = #{union ? "String | Symbol" : "String"}
        type menu = tea
        class Kept
          def pick: [A, B] () -> nil
          def value: () -> nil
        end
      end
    RBS
    File.write(File.join(@copy, "lib/items.rb"), body)
    File.write(File.join(@copy, "sig/items.rbs"), sig)
    status, rows, = tydy(*command, "--write")
    if expected
      assert_equal 0, status, rows.inspect
      assert_equal body.sub("pick() # $ #{args}", "pick() # $ #{expected}"), file("lib/items.rb")
      expansion = union ? "(::String | ::Symbol)" : "(::String)"
      assert_equal sig.sub(/^  type tea = String.*\n/, "").sub("menu = tea", "menu = #{expansion}"), file("sig/items.rbs")
    else
      assert_equal 1, status, rows.inspect
      assert_equal "refused", rows.last.dig("result", "verdict")
      assert_equal body, file("lib/items.rb")
      assert_equal sig, file("sig/items.rbs")
    end
  end

  def test_standalone_and_nested_positions
    check("tea, ::tea", "::String, ::tea")
    check("::tea, tea", "::tea, ::String")
    check("tea, tea", "::String, ::String")
    check("Array[tea], tea?", "Array[(::String)], (::String)?")
  end

  def test_a_union_keeps_precedence_inside_an_optional
    check("tea, tea?", "::String | ::Symbol, (::String | ::Symbol)?", union: true)
  end

  def test_keys_literals_and_multibyte_text
    check('{tea: tea, tag: "🍵", sym: :tea}, tea', '{tea: (::String), tag: "🍵", sym: :tea}, ::String')
  end

  def test_incomplete_parse_and_alias_rename
    check("(tea), Integer", nil)
    check("tea, Array[", nil)
    check("tea, ::tea", nil, %w[rename-type Lib::tea leaf])
  end

  def test_the_caller_supplies_its_own_variable_scope
    args = Tydy::TypeArguments.parse("A, Array[A]", [:A])
    assert_instance_of RBS::Types::Variable, args.first
    assert_instance_of RBS::Types::Variable, args.last.args.first
    assert_instance_of RBS::Types::ClassInstance, Tydy::TypeArguments.parse("A").first
  end
end
