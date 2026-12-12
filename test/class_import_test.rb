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

  def check(header, name, replacement, bound: false)
    body = "class Kept\n  def value = nil\n  def stable = nil\nend\n"
    type = bound ? "[X < #{name}] () -> X?" : "() -> #{name}?"
    consumer = "# 🍵\n#{header}\nclass Kept\n  def value: #{type}\n  def stable: () -> ::Gone?\nend\n"
    File.write(File.join(@copy, "lib/items.rb"), ITEMS + body)
    File.write(File.join(@copy, "sig/items.rbs"), ITEMS)
    File.write(File.join(@copy, "sig/consumer.rbs"), consumer)
    status, rows, = tydy("class", "Lib::Gone", "New", "--write")
    if replacement
      assert_equal 0, status, rows.inspect
      expected = ITEMS.sub("class Gone", "class New")
      assert_equal expected + body, file("lib/items.rb")
      assert_equal expected, file("sig/items.rbs")
      assert_equal consumer.sub(type, type.sub(name, replacement)), file("sig/consumer.rbs")
    else
      assert_equal 1, status, rows.inspect
      assert_equal "an RBS use directive names ::Lib::Gone", kind(rows, "blocker").first.fetch("reason")
      assert_equal ITEMS + body, file("lib/items.rb")
      assert_equal ITEMS, file("sig/items.rbs")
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
    check("use Lib::Gone as Saved", "Saved", nil)
  end
end
