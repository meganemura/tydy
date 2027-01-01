# frozen_string_literal: true

require_relative "test_helper"

# A generator may write what an object of a class in one state gives as an
# interface held by the class, and name it beside the class alone
# (`::Owner & ::Owner::_Fresh`). Only an object of the class has that type, so
# the class answers, and the member is the method of the class.
class CompanionInterfaceTest < Minitest::Test
  include FixtureProject

  FIXTURE = "nil_union"
  SIG = "sig/shelf.rbs"
  RUBY = "lib/shelf.rb"
  TYPED = "::Owner & ::Owner::_Fresh"

  def companion(result: "(#{TYPED}) | nil", more: "")
    edit(SIG) do
      original(SIG, fixture: FIXTURE).sub("def owner: () -> Owner?", "def owner: () -> (#{result})") + "\ninterface ::Owner::_Fresh\n  def label: () -> String\nend\n#{more}"
    end
  end

  def edit(path)
    full = File.join(copy(FIXTURE), path)
    File.write(full, yield(File.read(full)))
  end

  def refused(target, name)
    status, lines, = tydy("rename", target, name, fixture: FIXTURE)
    assert_equal 1, status, lines.inspect
    kind(lines, "blocker").map { _1["reason"] }
  end

  def test_the_member_is_renamed_with_the_class
    companion
    status, lines, = tydy("rename", "Owner#label", "title", "--write", fixture: FIXTURE)
    assert_equal 0, status, lines.inspect
    assert_includes file(RUBY), "shelf.owner.title"
    assert_includes file(SIG), "interface ::Owner::_Fresh\n  def title: () -> String"
  end

  def test_a_typed_call_reaches_the_class
    companion(result: TYPED)
    status, lines, = tydy("rename", "Owner#label", "title", "--write", fixture: FIXTURE)
    assert_equal 0, status, lines.inspect
    assert_includes file(RUBY), "shelf.owner.title"
  end

  def test_another_class_of_the_name_leaves_the_call_and_the_member
    companion
    status, lines, = tydy("rename", "Badge#label", "title", "--write", fixture: FIXTURE)
    assert_equal 0, status, lines.inspect
    assert_includes file(RUBY), "shelf.owner.label"
    assert_includes file(SIG), "interface ::Owner::_Fresh\n  def label: () -> String"
  end

  # Any object may stand behind an interface that is named alone.
  def test_one_other_use_keeps_the_refusal
    ["def show: (::Owner::_Fresh) -> void", "def show: (Owner::_Fresh) -> void", "def show: (::Badge & ::Owner::_Fresh) -> void"].each do |member|
      companion(more: "\nclass Desk\n  #{member}\nend\n")
      assert_includes refused("Badge#label", "title").join, "(no_method) on ((#{TYPED}) | nil)", member
    end
  end

  def test_a_use_in_a_comment_of_the_ruby_keeps_the_refusal
    companion
    edit(RUBY) { "#{_1}\n# @type var one: ::Owner::_Fresh\n" }
    assert_includes refused("Badge#label", "title").join, "(no_method)"
  end

  def test_a_member_of_the_new_name_is_refused
    companion
    edit(SIG) { _1.sub("_Fresh\n", "_Fresh\n  def title: () -> String\n") }
    assert_includes refused("Owner#label", "title"), "the interface ::Owner::_Fresh has a method title already"
  end
end
