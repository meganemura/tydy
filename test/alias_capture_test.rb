# frozen_string_literal: true

# A class alias does not appear in class_decls. An outer alias is
# still visible when no enclosing namespace introduces that name.
require "test_helper"

class AliasCaptureTest < Minitest::Test
  include FixtureProject

  ITEMS = "module Lib\n  class Gone\n  end\n  class Other\n  end\nend\nclass Gone\nend\n"

  def setup
    @copy = Dir.mktmpdir("alias")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
  end

  def check(name, expected, header: "class New = Object", changed_header: header, nesting: :module)
    source = case nesting
             when :module then "module Lib\n  class Kept\n    def value = nil\n  end\nend\n"
             when :compact then "class Lib::Kept\n  def value = nil\nend\n"
             when :root then "class Kept\n  def value = nil\nend\n"
             end
    sig = "#{header}\n" + source.sub(" = nil", ": () -> #{name}?")
    File.write(File.join(@copy, "lib/items.rb"), ITEMS + source)
    File.write(File.join(@copy, "sig/items.rbs"), ITEMS)
    File.write(File.join(@copy, "sig/consumer.rbs"), sig)
    status, rows, = tydy("class", "Lib::Gone", "New", "--write")
    if expected
      assert_equal 0, status, rows.inspect
      assert_equal sig.sub(header, changed_header).sub("-> #{name}?", "-> #{expected}?"), file("sig/consumer.rbs")
      assert_equal ITEMS.sub("class Gone", "class New"), file("sig/items.rbs")
      assert_equal file("sig/items.rbs") + source, file("lib/items.rb")
    else
      assert_equal 1, status, rows.inspect
      assert_equal "::Lib::New is already an RBS alias", kind(rows, "blocker").first.fetch("reason")
      assert_equal sig, file("sig/consumer.rbs")
      assert_equal ITEMS, file("sig/items.rbs")
      assert_equal ITEMS + source, file("lib/items.rb")
    end
  end

  def test_only_a_nearer_binding_captures_a_relative_reference
    check("New", "::New")
    check("::New", "::New")
    check("New", "New", nesting: :root)
    check("New", "New", nesting: :compact)
  end

  def test_imports_take_precedence_over_lexical_lookup
    check("New", "::New", header: "use Lib::*\nclass New = Object")
    check("New", "New", header: "use Lib::Other as New\nclass New = Object")
  end

  def test_preserve_the_alias_even_when_its_target_is_renamed
    check("New", "::New", header: "class New = Lib::Gone", changed_header: "class New = Lib::New")
    check("::New", "::New", header: "use Lib::*\nclass New = Lib::Gone", changed_header: "use Lib::*\nclass New = ::Lib::New")
  end

  def test_a_suffix_can_also_need_an_edit
    check("New::Gone", "::Lib::New", header: "module New = Lib")
    check("New::Other", "::New::Other", header: "module New = Lib")
  end

  def test_deletion_introduces_no_new_binding
    sig = "class Lib::TydyDeleted = Object\n"
    File.write(File.join(@copy, "lib/items.rb"), ITEMS)
    File.write(File.join(@copy, "sig/items.rbs"), ITEMS)
    File.write(File.join(@copy, "sig/consumer.rbs"), sig)
    status, rows, = tydy("delete-class", "Lib::Gone", "--write")
    assert_equal 0, status, rows.inspect
    assert_equal sig, file("sig/consumer.rbs")
    assert_equal ITEMS.sub("  class Gone\n  end\n", ""), file("sig/items.rbs")
  end

  def test_an_alias_already_at_the_destination_blocks_the_write
    check("New", nil, header: "class Lib::New = Object")
  end
end
