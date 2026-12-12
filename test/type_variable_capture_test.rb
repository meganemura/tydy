# frozen_string_literal: true

# New can denote the destination class or a type parameter. Change
# the spelling only in scopes where the parameter would bind it.
require "test_helper"

class TypeVariableCaptureTest < Minitest::Test
  include FixtureProject

  def setup
    @copy = Dir.mktmpdir("variables")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
  end

  def check(original, expected, generic: false, singleton: false)
    owner = generic ? "Kept[New]" : "Kept"
    name = singleton ? "self.value" : "value"
    ruby = "module Lib\n  class Gone\n  end\n  class Kept\n    def #{name} = nil\n  end\nend\n"
    sig = "module Lib\n  class Gone\n  end\n  class #{owner}\n    def #{name}: #{original}\n  end\nend\n"
    File.write(File.join(@copy, "lib/items.rb"), ruby)
    File.write(File.join(@copy, "sig/items.rbs"), sig)
    status, rows, = tydy("class", "Lib::Gone", "New", "--write")
    assert_equal 0, status, rows.inspect
    assert_equal ruby.sub("class Gone", "class New"), file("lib/items.rb")
    assert_equal sig.sub("class Gone", "class New").sub(original, expected), file("sig/items.rbs")
  end

  def test_method_and_class_binders
    check("[New] () -> Gone?", "[New] () -> ::Lib::New?")
    check("() -> Gone?", "() -> ::Lib::New?", generic: true)
    check("[New] () -> [New, Gone]?", "[New] () -> [New, ::Lib::New]?")
    check("[New] () -> ::Lib::Gone?", "[New] () -> ::Lib::New?")
  end

  def test_each_overload_has_its_own_parameters
    check("[New] () -> Gone? | () -> Gone?", "[New] () -> ::Lib::New? | () -> New?")
    check("() -> Gone? | [New] () -> Gone?", "() -> New? | [New] () -> ::Lib::New?")
  end

  def test_class_parameters_are_out_of_scope_in_singleton_methods
    check("() -> Gone?", "() -> New?", generic: true, singleton: true)
    check("[New] () -> Gone?", "[New] () -> ::Lib::New?", singleton: true)
  end

  def test_a_bound_can_refer_to_the_renamed_class
    check("[New, X < Gone] () -> X?", "[New, X < ::Lib::New] () -> X?")
  end
end
