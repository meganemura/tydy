# frozen_string_literal: true

# A missed local alias can fall back to a different real alias, so
# type-checking the use after deleting its declaration is insufficient.
require "test_helper"

class InlineAliasBoundTest < Minitest::Test
  include FixtureProject

  def setup
    @copy = Dir.mktmpdir("alias-bounds")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
  end

  def check(params, expected, method_type, updated)
    body = "# rbs_inline: enabled\nmodule Lib\n  class Kept\n    #: #{method_type}\n    def value = nil\n  end\nend\n"
    sig = <<~RBS
      # 🍵
      type tea = Integer
      module Lib
        type tea = String
        type cup[#{params}] = X
        class Kept
          def value: #{method_type}
        end
      end
    RBS
    File.write(File.join(@copy, "sig/items.rbs"), sig)
    File.write(File.join(@copy, "lib/items.rb"), body)
    status, rows, = tydy("inline-type", "Lib::tea", "--write")
    assert_equal 0, status, rows.inspect
    assert_equal sig.sub("  type tea = String\n", "").sub(params, expected).sub(method_type, updated), file("sig/items.rbs")
    assert_equal body.sub(method_type, updated), file("lib/items.rb")
  end

  def test_parameters_of_another_alias
    ["<", ">", "="].each do |role|
      check("X #{role} tea", "X #{role} (::String)", "() -> nil", "() -> nil")
    end
  end

  def test_method_bounds_in_both_sources
    ["<", ">"].each do |role|
      check("X > Array[tea]", "X > Array[(::String)]", "[X #{role} tea] () -> X?", "[X #{role} (::String)] () -> X?")
    end
  end

  def test_a_wildcard_can_override_local_resolution_in_a_generated_bound
    body = "# rbs_inline: enabled\n# @rbs use Lib::*\nclass Kept\n  #: [X < tea] () -> X?\n  def value = nil\nend\n"
    sig = "type tea = Integer\ntype other = tea\nmodule Lib\n  type tea = String\nend\nclass Kept\n  def value: [X < ::Lib::tea] () -> X?\nend\n"
    File.write(File.join(@copy, "sig/items.rbs"), sig)
    File.write(File.join(@copy, "lib/items.rb"), body)
    status, rows, = tydy("inline-type", "tea", "--write")
    assert_equal 1, status
    assert_includes kind(rows, "blocker").first.fetch("reason"), "use directive"
    assert_equal sig, file("sig/items.rbs")
    assert_equal body, file("lib/items.rb")

    qualified = body.sub("X < tea", "X < ::Lib::tea")
    File.write(File.join(@copy, "lib/items.rb"), qualified)
    status, rows, = tydy("inline-type", "tea", "--write")
    assert_equal 0, status, rows.inspect
    assert_equal qualified, file("lib/items.rb")
    assert_equal sig.sub("type tea = Integer\n", "").sub("other = tea", "other = (::Integer)"), file("sig/items.rbs")
  end

  def test_the_root_alias_and_record_keys_are_unrelated
    check("X > ::tea", "X > ::tea",
          '[X < tea] () -> { tea: tea, tag: :tea, text: "tea" }?',
          '[X < (::String)] () -> { tea: (::String), tag: :tea, text: "tea" }?')
  end
end
