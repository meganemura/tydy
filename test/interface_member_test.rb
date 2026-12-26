# frozen_string_literal: true

require_relative "test_helper"

# A class that takes its methods from an interface it includes. The interface
# says that the object answers, never whose body does, so a call typed to the
# interface's member reaches the def of the class or of a module it includes.
class InterfaceMemberTest < Minitest::Test
  include FixtureProject

  FIXTURE = "interface_member"
  SIG = "sig/shelf.rbs"
  RUBY = "lib/shelf.rb"

  def test_a_method_the_class_defines
    renamed("Book#label", "caption", %(    "shelf of " + caption), "  def caption\n", %(    caption + " from " + place), "book.place + book.caption")
    refute_includes file(SIG), "def label"
  end

  def test_a_method_a_module_defines
    renamed("Shelved#place", "spot", "  def spot\n", %(    label + " from " + spot), "book.spot + book.label")
    refute_includes file(SIG), "def place"
  end

  def test_a_class_in_another_namespace_does_not_override_the_module
    edit(RUBY) { |text| text + "\nmodule Other\n  class Book\n    def place = 1\n  end\nend\n" }
    edit(SIG) { |text| text + "\nmodule Other\n  class Book\n    def place: () -> Integer\n  end\nend\n" }
    renamed("Shelved#place", "spot", "book.spot + book.label", "def place = 1")
  end

  def test_a_module_whose_signature_leaves_the_method_out
    edit(SIG) { _1.sub("module Shelved : _Record\n  def place: () -> String\n", "module Shelved : _Record\n") }
    renamed("Shelved#place", "spot", "  def spot\n", "book.spot + book.label")
  end

  # The body is the class's then, so every call stays with it.
  def test_a_method_that_the_class_writes_over_the_module
    edit(RUBY) { _1.sub("  def lend\n", "  def place = \"desk\"\n\n  def lend\n") }
    status, lines, = tydy("rename", "Shelved#place", "spot", fixture: FIXTURE)

    assert_equal 0, status, lines.inspect
    assert_equal ["lib/shelf.rb", "sig/shelf.rbs"], kind(lines, "edit").map { _1["path"] }
  end

  def test_a_method_of_the_class_that_calls_the_module_by_super
    edit(RUBY) { _1.sub("  def lend\n", "  def place = super.upcase\n\n  def lend\n") }
    status, lines, = tydy("rename", "Shelved#place", "spot", fixture: FIXTURE)

    assert_equal 1, status, lines.inspect
  end

  {
    "modifier" => 'def place = "desk" if false',
    "branch" => 'if false; def place = "desk"; end',
    "block" => '0.times { def place = "desk" }'
  }.each do |form, code|
    define_method("test_refuses_an_override_inside_a_#{form}") do
      edit(RUBY) { _1.sub("  def lend\n", "  #{code}\n\n  def lend\n") }
      before = [file(RUBY), file(SIG)]
      status, lines, = tydy("rename", "Shelved#place", "spot", "--strict", "--write", fixture: FIXTURE)

      assert_equal 1, status, lines.inspect
      assert_equal before, [file(RUBY), file(SIG)]
    end
  end

  def test_a_name_that_send_takes
    renamed("Book#lend", "hand_out", "book.send(:hand_out)")
  end

  private

  def renamed(target, name, *texts)
    status, lines, err = tydy("rename", target, name, "--write", fixture: FIXTURE)
    assert_equal 0, status, "#{lines.inspect} #{err}"
    texts.each { assert_includes file(RUBY), _1 }
    assert_includes file(SIG), "interface _Record\n"
    assert_includes file(SIG), "def #{name}: () -> String"
  end

  def edit(path, &)
    full = File.join(copy(FIXTURE), path)
    File.write(full, yield(File.read(full)))
  end
end
