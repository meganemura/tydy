# frozen_string_literal: true

require_relative "test_helper"

# A call through an interface that lists the classes behind it with
# `%a{implemented_by: ...}` reaches those classes, as a call on a union of
# them would. Without the list, or with a list tydy can show is wrong, the
# call is refused.
class ImplementedByTest < Minitest::Test
  include FixtureProject

  FIXTURE = "implemented_by"
  SIG = "sig/shelf.rbs"
  RUBY = "lib/shelf.rb"

  def test_a_call_through_a_listed_interface_is_renamed_with_the_family
    status, lines, = tydy("rename", "Article#title", "label", "--write", fixture: FIXTURE)
    assert_equal 0, status, lines.inspect
    assert_includes file(RUBY), %("# " + label)
    assert_includes file(SIG), "interface _Titled\n  def label: () -> String\nend"
    assert_equal ["class Note\n  def title"], file(SIG).scan(/class \w+\n  def title/), file(SIG)
  end

  def test_a_class_outside_the_list_leaves_the_call
    status, lines, = tydy("rename", "Note#title", "label", "--write", fixture: FIXTURE)
    assert_equal 0, status, lines.inspect
    assert_includes file(RUBY), %("# " + title)
    assert_includes file(SIG), "interface _Titled\n  def title: () -> String\nend"
  end

  def test_an_interface_with_no_list_keeps_the_refusal
    edit(SIG) { _1.sub("%a{implemented_by: ::Page, ::Section}\n", "") }
    assert_refused("Article#title", "the call goes through the interface ::_Titled#title, and an object of ::Article may stand behind it")
  end

  def test_a_list_that_reaches_another_method_of_the_name_is_refused
    edit(SIG) { _1.sub("::Page, ::Section}", "::Page, ::Section, ::Note}") }
    assert_refused("Article#title",
      "the interface ::_Titled lists ::Page, ::Section, ::Note, and a call through it reaches ::Article#title, ::Section#title and also ::Note#title")
  end

  def test_a_partial_rename_points_to_the_whole_family_without_changing_it
    edit(SIG) { _1.sub("::Page, ::Section}", "::Page, ::Section, ::Note}") }
    before = [file(RUBY), file(SIG)]
    status, lines, = tydy("rename", "Article#title", "label", "--write", fixture: FIXTURE)
    assert_equal 1, status, lines.inspect
    advice = kind(lines, "blocker").map { _1["fix"] }.join
    assert_includes advice, "tydy refs ::_Titled#title"
    status, lines, = tydy("refs", "::_Titled#title", fixture: FIXTURE)
    assert_equal 0, status, lines.inspect
    assert_equal %w[::Article#title ::Note#title ::Section#title], lines.last.dig("result", "family").sort
    assert_equal before, [file(RUBY), file(SIG)]
  end

  def test_an_includer_the_list_leaves_out_is_refused
    edit(SIG) { _1.sub("class Note\n", "class Note\n  include Headed\n") }
    edit(RUBY) { _1.sub("class Note\n", "class Note\n  include Headed\n") }
    assert_refused("Article#title", "::Note includes ::Headed, whose self type is ::_Titled, and the implemented_by annotation does not list it")
  end

  def test_a_class_no_rbs_declares_is_refused
    edit(SIG) { _1.sub("::Page, ::Section}", "::Page, ::Section, ::Shelf}") }
    assert_refused("Article#title", "the implemented_by annotation of ::_Titled lists ::Shelf, which no RBS declares as a class")
  end

  def test_a_class_without_the_interface_method_is_refused
    edit(SIG) { _1.sub("::Page, ::Section}", "::Page, ::Section, ::Shelf}") + "\nclass Shelf\nend\n" }
    edit(RUBY) { _1 + "\nclass Shelf\nend\n" }
    assert_refused("Article#title", "the implemented_by annotation of ::_Titled lists ::Shelf, which has no method title that ::_Titled declares")
  end

  def test_a_name_that_is_not_a_class_is_refused
    edit(SIG) { _1.sub("::Page, ::Section}", "::Page, section}") }
    assert_refused("Article#title", %(the implemented_by annotation of ::_Titled names "section", which is not a class name))
  end

  private

  def edit(path)
    copy(FIXTURE)
    full = File.join(@copy, path)
    File.write(full, yield(File.read(full)))
  end

  def assert_refused(method, reason)
    before = [file(RUBY), file(SIG)]
    status, lines, = tydy("rename", method, "label", "--write", fixture: FIXTURE)
    assert_equal 1, status, lines.inspect
    assert_includes kind(lines, "blocker").map { _1["reason"] }, reason
    assert_equal before, [file(RUBY), file(SIG)]
  end
end
