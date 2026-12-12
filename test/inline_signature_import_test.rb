# frozen_string_literal: true

# The effective use map alone cannot see an overwritten explicit import.
require "test_helper"

class InlineSignatureImportTest < Minitest::Test
  include FixtureProject

  def setup
    @copy = Dir.mktmpdir("signature-imports")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
  end

  def check(header, type, expected, reason: nil)
    aliases = <<~RBS
      type tea = Integer
      module Lib
        type tea = String
        type other = Symbol
        type menu = tea
      end
      module Store = Lib
    RBS
    original = "#{header}\nclass Kept\n  def value: () -> #{type}?\nend\n"
    File.write(File.join(@copy, "lib/items.rb"), "class Kept\n  def value = nil\nend\n")
    File.write(File.join(@copy, "sig/items.rbs"), aliases)
    File.write(File.join(@copy, "sig/consumer.rbs"), original)
    stable = "use Lib::*\nclass Stable\n  def value: () -> ::tea?\nend\n"
    File.write(File.join(@copy, "sig/stable.rbs"), stable)
    status, rows, = tydy("inline-type", "Lib::tea", "--write")
    assert_equal stable, file("sig/stable.rbs")
    if reason
      assert_equal 1, status, rows.inspect
      assert_includes kind(rows, "blocker").first.fetch("reason"), reason
      assert_equal original, file("sig/consumer.rbs")
      assert_equal aliases, file("sig/items.rbs")
    else
      assert_equal 0, status, rows.inspect
      assert_equal original.sub("-> #{type}?", "-> #{expected}?"), file("sig/consumer.rbs")
      assert_equal aliases.sub("  type tea = String\n", "").sub("menu = tea", "menu = (::String)"), file("sig/items.rbs")
    end
  end

  def test_resolved_aliases_and_unrelated_positions
    check("use Lib::*", "tea", "(::String)")
    check("use Lib::*", "::tea", "::tea")
    check("use Lib as L", "L::tea", "(::String)")
    check("use Store as L", "L::tea", "(::String)")
    check("use Lib::*", '{tag: "🍵", tea: Array[tea], other: ::tea}', '{tag: "🍵", tea: Array[(::String)], other: ::tea}')
  end

  def test_the_last_clause_controls_the_binding
    check("use Lib::other as tea\nuse Lib::*", "tea", "(::String)")
    check("use Lib::*\nuse Lib::other as tea", "tea", "tea")
  end

  def test_direct_uses_block_deletion_even_when_shadowed
    ["use Lib::tea as saved", "use Lib::tea\nuse Lib::other as tea", "use Store::tea"].each do |use|
      check(use, "::tea", nil, reason: "use directive names")
    end
  end

  def test_unresolved_and_generated_signatures_remain_outside_the_edit
    check("# resolve-type-names: false\nuse Lib::*", "::Lib::tea", nil, reason: "resolution is disabled")
    check("# Generated automatically\nuse Lib::*", "tea", nil, reason: "use is generated")
  end

  def test_an_unused_direct_import_through_a_nested_namespace_blocks_inlining
    aliases = <<~RBS
      module Lib
        module Nested
          type packet = String
          type menu = packet
        end
      end
      module Store = Lib
    RBS
    original = "use Store::Nested::packet as saved\nuse Store::Nested::menu as saved\n"
    File.write(File.join(@copy, "sig/items.rbs"), aliases)
    File.write(File.join(@copy, "sig/consumer.rbs"), original)

    status, rows, = tydy("inline-type", "Lib::Nested::packet", "--write")

    assert_equal 1, status, rows.inspect
    assert_includes kind(rows, "blocker").first.fetch("reason"), "use directive names"
    assert_equal original, file("sig/consumer.rbs")
    assert_equal aliases, file("sig/items.rbs")
  end
end
