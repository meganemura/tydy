# frozen_string_literal: true

# RBS method_type.each_type skips type parameters. A nil body may
# still type check after a bound loses its declaration.
require "test_helper"

class ClassBoundTest < Minitest::Test
  include FixtureProject

  ITEMS = "module Lib\n  class Gone\n  end\n  class Other\n  end\nend\nclass Gone\nend\n"

  def setup
    @copy = Dir.mktmpdir("bounds")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
  end

  def check(sig, expected, nested: false, body: nil)
    ruby = body || (sig.include?("def value") ? "class Kept\n  def value = nil\nend\n" : "class Kept\nend\n")
    if nested
      ruby = "module Lib\n#{ruby}end\n"
      sig = "module Lib\n#{sig}end\n"
      expected = "module Lib\n#{expected}end\n"
    end
    File.write(File.join(@copy, "lib/items.rb"), ITEMS + ruby)
    File.write(File.join(@copy, "sig/items.rbs"), ITEMS)
    File.write(File.join(@copy, "sig/consumer.rbs"), sig)
    if sig != expected
      status, rows, = tydy("delete-class", "Lib::Gone", "--write")
      assert_equal 1, status, rows.inspect
      assert_equal "sig/consumer.rbs", kind(rows, "blocker").first.fetch("path")
      assert_equal sig, file("sig/consumer.rbs")
      assert_equal ITEMS, file("sig/items.rbs")
      assert_equal ITEMS + ruby, file("lib/items.rb")
    end
    status, rows, = tydy("class", "Lib::Gone", "New", "--write")
    assert_equal 0, status, rows.inspect
    assert_equal expected, file("sig/consumer.rbs")
  end

  def test_class_parameter_types
    ["X < Lib::Gone", "X > ::Lib::Gone", "X = Lib::Gone"].each do |param|
      sig = "class Kept[#{param}]\nend\n"
      check(sig, sig.sub("Gone", "New"))
    end
  end

  def test_method_parameter_types
    ["X < Array[Lib::Gone]", "X > ::Lib::Gone", "X < Lib::Gone, Y > Gone"].each do |param|
      sig = "class Kept\n  def value: [#{param}] () -> X?\nend\n"
      check(sig, sig.sub("Gone", "New"))
    end
  end

  def test_module_self_type_arguments
    sig = "module Kept : Array[Gone]\nend\n"
    check(sig, sig.sub("Gone", "New"), nested: true, body: "module Kept\nend\n")
    sig = "use Lib::*\ninterface _HasValue[T]\n  def value: () -> T\nend\nmodule Kept : _HasValue[Gone]\nend\n"
    check(sig, sig.sub("Gone", "::Lib::New"), body: "module Kept\nend\n")
  end

  def test_a_module_self_type_can_name_a_nested_class
    sig = "module Kept : Gone\n  class Gone\n  end\nend\n"
    check(sig, sig, nested: true, body: sig.sub(" : Gone", ""))
  end

  def test_relative_bound_uses_lexical_scope
    sig = "class Kept\n  def value: [X < Gone] () -> X?\nend\n"
    check(sig, sig.sub("Gone", "New"), nested: true)
    check(sig, sig)
  end
end
