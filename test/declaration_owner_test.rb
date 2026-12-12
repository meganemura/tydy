# frozen_string_literal: true

# A qualified declaration has its own path. Renaming an owner must
# update that path even when the declaration refers to a different type.
require "test_helper"

class DeclarationOwnerTest < Minitest::Test
  include FixtureProject

  ITEMS = "module Lib\n  class Gone\n  end\n  class Other\n  end\nend\nclass Gone\nend\n"

  def setup
    @copy = Dir.mktmpdir("declarations")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
  end

  def check(sig, expected, deletion: false)
    prefix = "# 🍵\n"
    File.write(File.join(@copy, "lib/items.rb"), ITEMS)
    File.write(File.join(@copy, "sig/items.rbs"), ITEMS)
    File.write(File.join(@copy, "sig/consumer.rbs"), prefix + sig)
    if deletion
      status, rows, = tydy("delete-class", "Lib::Gone", "--write")
      assert_equal 1, status, rows.inspect
      assert_equal "sig/consumer.rbs", kind(rows, "blocker").first.fetch("path")
      assert_equal prefix + sig, file("sig/consumer.rbs")
      assert_equal ITEMS, file("sig/items.rbs")
      assert_equal ITEMS, file("lib/items.rb")
    end
    status, rows, = tydy("class", "Lib::Gone", "New", "--write")
    assert_equal 0, status, rows.inspect
    assert_equal prefix + expected, file("sig/consumer.rbs")
    assert_equal ITEMS.sub("class Gone", "class New"), file("sig/items.rbs")
    assert_equal file("sig/items.rbs"), file("lib/items.rb")
  end

  def test_alias_declaration_and_target_are_independent
    check("class Lib::Gone::A = Object\n", "class Lib::New::A = Object\n", deletion: true)
    check("module Lib::Gone::M = Kernel\n", "module Lib::New::M = Kernel\n", deletion: true)
    check("class Lib::Gone::A = Lib::Gone\n", "class Lib::New::A = Lib::New\n")
    check("class ::Gone::A = Lib::Gone\n", "class ::Gone::A = Lib::New\n")
  end

  def test_relative_and_absolute_declarations_inside_a_namespace
    check("use Lib::*\nmodule Lib\n  class Gone::A = Object\nend\n",
          "use Lib::*\nmodule Lib\n  class New::A = Object\nend\n")
    check("class Gone\n  class ::Lib::Gone::A = Object\nend\n",
          "class Gone\n  class ::Lib::New::A = Object\nend\n")
  end

  def test_other_declarations_with_qualified_names
    sig = "Lib::Gone::X: Integer\ntype Lib::Gone::record = String\ninterface Lib::Gone::_A\nend\n"
    check(sig, sig.gsub("Gone", "New"), deletion: true)
  end
end
