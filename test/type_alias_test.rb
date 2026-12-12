# frozen_string_literal: true

require "test_helper"

class TypeAliasTest < Minitest::Test
  include FixtureProject

  def test_names_stay_absolute_and_optional_applies_to_the_union
    prepare(<<~RBS)
      # 商品
      class Store
        class Item
        end
        type entry = Item | Integer
      end
      class Market
        type entry = String
        def name: (entry) -> Store::entry?
      end
    RBS
    status, lines, = tydy("inline-type", "Store::entry", "--write")
    assert_equal 0, status, lines.inspect
    assert_includes file("sig/catalog.rbs"), "def name: (entry) -> (::Store::Item | ::Integer)?"
    refute_includes file("sig/catalog.rbs"), "type entry = Item"
  end

  def test_expands_comment_types_without_renaming_a_parameter
    prepare("class Market\n  type entry = String\n  def pick: (entry entry) -> entry\nend\n")
    File.write(File.join(@copy, "lib/market.rb"), <<~CODE)
      class Market
        # @rbs entry: entry
        #: (Market::entry entry) -> entry
        def pick(entry) = entry
      end
    CODE
    status, lines, = tydy("inline-type", "Market::entry", "--write")
    assert_equal 0, status, lines.inspect
    assert_includes file("lib/market.rb"), "# @rbs entry: (::String)"
    assert_includes file("lib/market.rb"), "#: ((::String) entry) -> (::String)"
  end

  def test_recursive_aliases_cannot_be_deleted
    prepare("type branch = Array[leaf]\ntype leaf = branch | nil\n")
    status, lines, = tydy("inline-type", "branch", "--write")
    assert_equal 1, status
    assert_includes kind(lines, "blocker").first.fetch("reason"), "recursive"
    assert_includes file("sig/catalog.rbs"), "type branch"
  end

  def test_an_unchecked_signature_can_still_refer_to_the_alias
    tydy()
    File.write(File.join(@copy, "outside.rbs"), "type current = Status::state\n")
    status, lines, = tydy("inline-type", "Status::state", "--write")
    assert_equal 1, status
    assert_equal "outside.rbs", kind(lines, "blocker").first.fetch("path")
    assert_equal original("sig/status.rbs"), file("sig/status.rbs")
  end

  def test_a_generated_reference_stops_the_entire_edit
    prepare("# Generated from catalog.rb\ntype entry = Status::state\n")
    status, lines, = tydy("inline-type", "Status::state", "--write")
    assert_equal 1, status
    assert_includes kind(lines, "blocker").first.fetch("reason"), "generated"
    assert_equal original("sig/status.rbs"), file("sig/status.rbs")
  end

  private

  def prepare(rbs)
    tydy()
    File.write(File.join(@copy, "sig/catalog.rbs"), rbs)
  end
end
