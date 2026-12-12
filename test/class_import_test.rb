# frozen_string_literal: true

# The same wildcard can stop exporting the old name and start
# exporting a new name, redirecting an unrelated type in either case.
require "test_helper"

class ClassImportTest < Minitest::Test
  include FixtureProject

  ITEMS = "module Lib\n  class Gone\n  end\n  class Other\n  end\nend\nclass Gone\nend\n"

  def setup
    @copy = Dir.mktmpdir("imports")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
  end

  def check(header, name, replacement, bound: false, after_header: header, aliased: false)
    body = "class Kept\n  def value = nil\n  def stable = nil\nend\n"
    type = bound ? "[X < #{name}] () -> X?" : "() -> #{name}?"
    consumer = "# 🍵\n#{header}\nclass Kept\n  def value: #{type}\n  def stable: () -> ::Gone?\nend\n"
    items = aliased ? ITEMS + "module Store = Lib\n" : ITEMS
    ruby = items.sub("module Store = Lib", "Store = Lib") + body
    File.write(File.join(@copy, "lib/items.rb"), ruby)
    File.write(File.join(@copy, "sig/items.rbs"), items)
    File.write(File.join(@copy, "sig/consumer.rbs"), consumer)
    status, rows, = tydy("class", "Lib::Gone", "New", "--write")
    if replacement
      assert_equal 0, status, rows.inspect
      expected = items.sub("class Gone", "class New")
      assert_equal ruby.sub("class Gone", "class New"), file("lib/items.rb")
      assert_equal expected, file("sig/items.rbs")
      assert_equal consumer.sub(header, after_header).sub(type, type.sub(name, replacement)), file("sig/consumer.rbs")
    else
      assert_equal 1, status, rows.inspect
      assert_equal "an RBS use directive names ::Lib::Gone", kind(rows, "blocker").first.fetch("reason")
      assert_equal ruby, file("lib/items.rb")
      assert_equal items, file("sig/items.rbs")
      assert_equal consumer, file("sig/consumer.rbs")
    end
  end

  def test_the_old_binding_can_fall_back_or_stay_with_an_alias
    check("use Lib::*", "Gone", "::Lib::New")
    check("use Lib::Other as Gone\nuse Lib::*", "Gone", "::Lib::New")
    check("use Lib::*\nuse Lib::Other as Gone", "Gone", "Gone")
  end

  def test_the_new_binding_can_capture_an_alias
    check("use Lib::Other as New\nuse Lib::*", "New", "::Lib::Other")
    check("use Lib::*\nuse Lib::Other as New", "New", "New")
    check("use Lib::*\nuse Lib::Other as New", "Gone", "::Lib::New")
  end

  def test_an_alias_has_its_own_spelling_and_extent
    check("use Lib as L", "L::Gone", "::Lib::New")
    check("use Lib as L", "L::Gone", "::Lib::New", bound: true)
    check("use Lib::Other as New\nuse Lib::*", "New", "::Lib::Other", bound: true)
    check("use Lib::Gone as Saved", "Saved", "::Lib::New", after_header: "use ::Lib::New as Saved")
    check("use Lib::Gone", "Gone", "::Lib::New", after_header: "use ::Lib::New as Gone")
    check("use Lib::Gone, Lib::Other as Gone", "Gone", "Gone", after_header: "use ::Lib::New as Gone, Lib::Other as Gone")
    check("use Lib::Gone::*", "::Gone", nil)
    check("use Lib::Gone as New", "New", nil)
    check("use Store::Gone as Saved", "Saved", "::Lib::New", after_header: "use ::Lib::New as Saved", aliased: true)
  end
end
