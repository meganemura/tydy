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

  private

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
