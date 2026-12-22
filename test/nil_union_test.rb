# frozen_string_literal: true

require_relative "test_helper"

# A call the checker refuses on a receiver that may be nil runs only on the
# other alternatives, since nil would raise. It reaches what they answer
# the name with, unless nil answers the name too.
class NilUnionTest < Minitest::Test
  include FixtureProject

  FIXTURE = "nil_union"
  SIG = "sig/shelf.rbs"
  RUBY = "lib/shelf.rb"

  def test_another_class_of_the_name_leaves_the_call
    status, lines, = tydy("rename", "Badge#label", "title", "--write", fixture: FIXTURE)
    assert_equal 0, status, lines.inspect
    assert_includes file(RUBY), "shelf.owner.label"
    assert_includes file(RUBY), "class Badge\n  def title"
  end

  def test_the_class_behind_the_nil_has_the_call_renamed
    status, lines, = tydy("rename", "Owner#label", "title", "--write", fixture: FIXTURE)
    assert_equal 0, status, lines.inspect
    assert_includes file(RUBY), "shelf.owner.title"
    assert_includes file(SIG), "class Owner\n  def title: () -> String"
    assert_includes file(RUBY), "class Badge\n  def label"
  end

  def test_an_alternative_without_the_name_keeps_the_refusal
    edit(RUBY) { _1.sub("shelf.owner.label", "shelf.crate.label") }
    assert_refused("Badge#label", "title", "the type checker could not resolve the call (no_method) on (::Owner | ::Crate | nil)")
  end

  def test_nil_with_its_own_method_missing_keeps_the_refusal
    edit(SIG) { _1 + "\nclass NilClass\n  def method_missing: (Symbol, *untyped) -> untyped\nend\n" }
    assert_refused("Badge#label", "title", "the type checker could not resolve the call (no_method) on (::Owner | nil)")
  end

  def test_a_new_name_nil_answers_is_refused
    assert_refused("Owner#label", "to_s",
      "the call runs on (::Owner | nil), and nil answers to_s, so after the rename a nil receiver would not raise")
  end

  # A generator writes an unsaved record as its class and an interface.
  # The object is one of the class, so the class answers the name.
  def test_an_intersection_with_an_interface_is_its_class
    edit(SIG) { fresh(_1, "def key: () -> nil") }
    status, lines, = tydy("rename", "Owner#label", "title", "--write", fixture: FIXTURE)
    assert_equal 0, status, lines.inspect
    assert_includes file(RUBY), "shelf.owner.title"
  end

  def test_an_interface_that_declares_the_name_keeps_the_refusal
    edit(SIG) { fresh(_1, "def label: () -> String") }
    assert_refused("Badge#label", "title", "the type checker could not resolve the call (no_method) on ((::Owner & ::Owner::_Fresh) | nil)")
  end

  # A file that no signature follows may give nil the new name.
  def test_a_text_that_makes_nil_answer_the_new_name
    { "class NilClass\n  def title = 1\nend" => 2, "def nil.title = 1" => 1, "module Kernel\n  attr_reader :title\nend" => 2, "nil.define_singleton_method(\"title\") { 1 }" => 1,
      "class Object\n  alias_method :title, :to_s\nend" => 2, "NilClass.define_method(:title) { 1 }" => 1 }.each do |text, line|
      with_text(text)
      assert_refused("Owner#label", "title",
        "the call runs on (::Owner | nil), and script/quiet.rb:#{line} may make nil answer title, so after the rename a nil receiver may not raise")
    end
  end

  # One that may give it any name says as little of the old one.
  def test_a_text_that_may_make_nil_answer_any_name
    ["class NilClass\n  def label = 1\nend", "class NilClass\n  def method_missing(name, *) = 1\nend", "class NilClass\n  include Quiet\nend", "NilClass.include(Quiet)",
     "[String, NilClass].each { |one| one.define_method(:title) { 1 } }", "open_class(NilClass)", "Quiet = NilClass", "class << nil\nend", "class NilClass\n  NAMES.each { |name| define_method(name) { 1 } }\nend",
     "include Quiet"].each do |text|
      with_text(text)
      assert_refused("Badge#label", "title", "the type checker could not resolve the call (no_method) on (::Owner | nil)")
    end
  end

  def test_a_text_that_only_reads_the_class_of_nil
    with_text("class NilClass\n  def other = 1\nend\nputs 1.is_a?(NilClass), NilClass.name\nclass Badge\n  attr_reader :title2\nend\ncase nil\nwhen NilClass then 1\nend\n")
    status, lines, = tydy("rename", "Owner#label", "title", "--write", fixture: FIXTURE)
    assert_equal 0, status, lines.inspect
  end

  # A script of an old Rails app starts with `include FileUtils`.
  def test_a_module_mixed_in_gives_nil_the_names_its_signatures_declare
    with_text("include FileUtils\nextend Quiet\nNilClass.extend(Quiet)\ninclude Shown\n")
    edit(SIG) { _1 + "\nmodule Shown\n  def caption: () -> String\n  private def title: () -> String\nend\n" }
    status, lines, = tydy("rename", "Owner#label", "title", fixture: FIXTURE)
    assert_equal 0, status, lines.inspect
    assert_refused("Owner#label", "caption",
      "the call runs on (::Owner | nil), and script/quiet.rb:4 may make nil answer caption, so after the rename a nil receiver may not raise")
  end

  def test_a_module_mixed_in_with_a_method_missing_gives_any_name
    with_text("include Shown\n")
    edit(SIG) { _1 + "\nmodule Shown\n  private def method_missing: (Symbol, *untyped) -> untyped\nend\n" }
    assert_refused("Badge#label", "title", "the type checker could not resolve the call (no_method) on (::Owner | nil)")
  end

  private

  def fresh(text, member)
    text.sub("def owner: () -> Owner?", "def owner: () -> ((Owner & Owner::_Fresh) | nil)")
        .sub("class Owner\n", "class Owner\n  interface _Fresh\n    #{member}\n  end\n\n")
  end

  def with_text(text)
    copy(FIXTURE)
    full = File.join(@copy, "script/quiet.rb")
    FileUtils.mkdir_p(File.dirname(full))
    File.write(full, text + "\n")
  end

  def edit(path)
    copy(FIXTURE)
    full = File.join(@copy, path)
    File.write(full, yield(File.read(full)))
  end

  def assert_refused(method, name, reason)
    copy(FIXTURE) unless @copy
    before = [file(RUBY), file(SIG)]
    status, lines, = tydy("rename", method, name, "--write", fixture: FIXTURE)
    assert_equal 1, status, lines.inspect
    assert_includes kind(lines, "blocker").map { _1["reason"] }, reason
    assert_equal before, [file(RUBY), file(SIG)]
  end
end
