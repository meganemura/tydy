# frozen_string_literal: true

# A method returning nil still type checks after the non-nil branch of
# its return type silently changes to another class with the same name.
require "test_helper"

class DeleteClassUseTest < Minitest::Test
  include FixtureProject

  ITEMS = "module Lib\n  class Gone\n  end\n  class Other\n  end\nend\nclass Gone\nend\n"

  def setup
    @copy = Dir.mktmpdir("uses")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
  end

  def check(imports, signature = "() -> Gone?", line: nil)
    ruby = ITEMS + "class Kept\n  def value = nil\nend\n"
    consumer = "#{imports}\nclass Kept\n  def value: #{signature}\nend\n"
    File.write(File.join(@copy, "lib/items.rb"), ruby)
    File.write(File.join(@copy, "sig/items.rbs"), ITEMS)
    File.write(File.join(@copy, "sig/consumer.rbs"), consumer)
    status, rows, = tydy("delete-class", "Lib::Gone", "--write")
    assert_equal consumer, file("sig/consumer.rbs")
    if line
      assert_equal 1, status, rows.inspect
      assert_empty kind(rows, "edit")
      assert_equal ["sig/consumer.rbs", line], kind(rows, "blocker").fetch(0).values_at("path", "line")
      assert_equal ruby, file("lib/items.rb")
      assert_equal ITEMS, file("sig/items.rbs")
    else
      assert_equal 0, status, rows.inspect
      assert_equal ruby.sub("  class Gone\n  end\n", ""), file("lib/items.rb")
      assert_equal ITEMS.sub("  class Gone\n  end\n", ""), file("sig/items.rbs")
    end
  end

  def test_a_wildcard_can_mask_the_top_level_name
    check("use Lib::*", line: 3)
    check("use Lib::*", "() -> ::Gone?")
  end

  def test_the_last_matching_import_selects_the_class
    check("use Lib::Other as Gone\nuse Lib::*", line: 4)
    check("use Lib::*\nuse Lib::Other as Gone")
  end

  def test_even_an_unused_explicit_import_names_its_target
    check("use Lib::Gone as Saved", "() -> Saved?", line: 1)
    check("use Lib::Gone as Saved", "() -> ::Gone?", line: 1)
    check("use Lib::Gone\nuse Lib::Other as Gone", line: 1)
  end

  def test_an_imported_prefix_can_be_shorter_than_its_target
    check("use Lib as L", "() -> L::Gone?", line: 3)
    ruby = ITEMS.sub("  class Gone\n", "  class Gone\n    def value = nil\n")
    signature = "use Lib as L\n" + ITEMS.sub("  class Gone\n", "  class Gone\n    def value: () -> L::Gone?\n")
    File.write(File.join(@copy, "lib/items.rb"), ruby)
    File.write(File.join(@copy, "sig/items.rbs"), signature)
    File.write(File.join(@copy, "sig/consumer.rbs"), "")
    status, rows, = tydy("delete-class", "Lib::Gone", "--write")
    assert_equal 0, status, rows.inspect
    assert_equal "use Lib as L\n" + ITEMS.sub("  class Gone\n  end\n", ""), file("sig/items.rbs")
  end

  def test_a_use_can_appear_only_in_a_method_type_parameter_bound
    check("use Lib::*", "[X < Gone] () -> X?", line: 3)
    check("use Lib::*", "[X < ::Gone] () -> X?")
  end
end
