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

  def test_a_subclass_can_answer_the_interface_through_a_mixin
    companion(result: TYPED, more: <<~RBS)
      module Rebate
        def label: () -> String
      end
      class Special < Owner
        include Rebate
      end
    RBS
    edit(RUBY) do |text|
      text.sub("Owner.new if rand > 0.5", "Special.new") + <<~CODE
        module Rebate
          def label = "rebate"
        end
        class Special < Owner
          include Rebate
        end
        puts Window.new.show(Shelf.new)
      CODE
    end
    before = file(RUBY)
    status, rows, = tydy("rename", "Owner#label", "title", "--write", fixture: FIXTURE)
    assert_equal 1, status, rows.inspect
    assert_equal before, file(RUBY)
    assert_equal "rebate\n", Open3.capture2e(RbConfig.ruby, RUBY, chdir: copy(FIXTURE)).first
  end

  def test_an_unrecorded_prepend_can_answer_the_interface
    companion(result: TYPED, more: <<~RBS)
      module Rebate
        def label: () -> String
      end
    RBS
    edit(RUBY) do |text|
      text.sub("Owner.new if rand > 0.5", "Owner.new") + <<~CODE
        module Rebate
          def label = "rebate"
        end
        class Owner
          prepend Rebate
        end
        puts Window.new.show(Shelf.new)
      CODE
    end
    before = file(RUBY)
    status, rows, = tydy("rename", "Owner#label", "title", "--write", fixture: FIXTURE)
    assert_equal 1, status, rows.inspect
    assert_equal before, file(RUBY)
    assert_equal "rebate\n", Open3.capture2e(RbConfig.ruby, RUBY, chdir: copy(FIXTURE)).first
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

  def test_an_absolute_name_through_a_class_alias_is_not_another_interface
    companion(more: "class ::Own = ::Owner\nclass Desk\n  def show: (::Own::_Fresh) -> void\nend\n")
    assert_includes refused("Badge#label", "title").join, "(no_method)"
  end

  def test_an_alias_in_a_comment_also_counts
    companion(more: "class ::Own = ::Owner\n")
    edit(RUBY) { "#{_1}\n# @type var one: ::Own::_Fresh\n" }
    assert_includes refused("Badge#label", "title").join, "(no_method)"
  end

  def test_a_non_ascii_namespace_is_part_of_the_class_name
    companion(more: <<~RBS)
      module Café
        class Owner
        end
      end
      class Desk
        def show: (::Café::Owner & ::Owner::_Fresh) -> void
      end
    RBS
    assert_includes refused("Badge#label", "title").join, "(no_method)"
  end

  def test_an_unrelated_unicode_interface_does_not_block_a_rename
    companion(more: "class Café\nend\ninterface ::Café::_Fresh\n  def label: () -> String\nend\n")
    status, lines, = tydy("rename", "Badge#label", "title", "--write", fixture: FIXTURE)
    assert_equal 0, status, lines.inspect
  end

  def movable_label
    companion(result: TYPED)
    [SIG, RUBY].each do |path|
      edit(path) { _1.sub("class Owner", "class Base\nend\nclass Owner < Base") }
    end
  end

  def test_pull_up_moves_only_the_class_signature
    movable_label
    status, lines, = tydy("pull-up", "Owner#label", "--write", fixture: FIXTURE)
    assert_equal 0, status, lines.inspect
    assert_includes file(SIG), "interface ::Owner::_Fresh\n  def label: () -> String"
  end

  def test_extract_module_moves_only_the_class_signature
    movable_label
    status, lines, = tydy("extract-module", "Owner", "Labels", "label", "--write", fixture: FIXTURE)
    assert_equal 0, status, lines.inspect
    assert_includes file(SIG), "interface ::Owner::_Fresh\n  def label: () -> String"
  end

  def test_a_call_through_an_alias_may_reach_another_implementation
    companion(result: "::Own::_Fresh", more: "class ::Own = ::Owner\n")
    edit(RUBY) { _1.sub("Owner.new if rand > 0.5", "Badge.new") + "\nOwn = Owner\n" }
    _, lines, = tydy("refs", "Owner#label", fixture: FIXTURE)
    assert_equal false, kind(lines, "result").first["complete"]
    status, lines, = tydy("rename", "Owner#label", "title", "--write", fixture: FIXTURE)
    assert_equal 1, status, lines.inspect
    assert_includes file(RUBY), "shelf.owner.label"
    assert_includes file(SIG), "interface ::Owner::_Fresh\n  def label: () -> String"
  end

  def test_a_module_alias_in_the_namespace_also_counts
    companion
    edit(SIG) do |text|
      "module Stock\nend\n" + text.gsub("::Owner", "::Stock::Owner").sub("class Owner", "class Stock::Owner") + <<~RBS
        module ::Depot = ::Stock
        class Desk
          def show: (::Depot::Owner::_Fresh) -> void
        end
      RBS
    end
    edit(RUBY) { "module Stock\nend\n" + _1.gsub("Owner", "Stock::Owner") }
    assert_includes refused("Badge#label", "title").join, "(no_method)"
  end

  def test_a_template_can_name_the_interface_without_the_class
    companion
    File.write(File.join(copy(FIXTURE), "show.html.erb"), "<%# @type var one: ::Owner::_Fresh %>")
    assert_includes refused("Badge#label", "title").join, "(no_method)"
  end

  def test_a_library_can_give_another_object_the_interface
    companion
    edit(SIG) { _1.lines.reject { |line| line.include?("def owner:") }.join }
    edit(RUBY) { _1.sub("Owner.new if rand > 0.5", "Object.const_get(:Badge).new") }
    repo = File.join(copy(FIXTURE), "repo")
    folder = File.join(repo, "shelves", "1.0")
    FileUtils.mkdir_p(folder)
    File.write(File.join(folder, "api.rbs"), "class Shelf\n  def owner: () -> ::Owner::_Fresh\nend\n")
    edit("Steepfile") { _1.sub("  check", "  repo_path #{repo.inspect}\n  library \"shelves\"\n  check") }
    status, lines, = tydy("rename", "Owner#label", "title", "--write", fixture: FIXTURE)
    assert_equal 1, status, lines.inspect
    assert_includes kind(lines, "blocker").map { _1["reason"] }.join, "interface"
    assert_includes file(RUBY), "shelf.owner.label"
  end
end
