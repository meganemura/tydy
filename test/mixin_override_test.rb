# frozen_string_literal: true

require_relative "test_helper"

# A call typed to the parent can run a module's method on a child.
class MixinOverrideTest < Minitest::Test
  include FixtureProject

  FIXTURE = "nil_union"
  SIG = "sig/shelf.rbs"
  RUBY = "lib/shelf.rb"

  def child(mix: "include", name: "label", declared: true)
    root = copy(FIXTURE)
    File.write(File.join(root, RUBY), <<~CODE)
      class Owner
        def label = "owner"
      end
      module Labels
        def #{name} = "child"
      end
      class Child < Owner
        #{mix} Labels
      end
      class Window
        def show(owner) = owner.label
      end
      puts Window.new.show(Child.new)
    CODE
    File.write(File.join(root, SIG), <<~RBS)
      class Owner
        def label: () -> String
      end
      module Labels
        def #{name}: () -> String
      end
      class Child < Owner
        #{declared ? "#{mix} Labels" : ""}
      end
      class Window
        def show: (::Owner) -> String
      end
    RBS
  end

  def result
    IO.popen([RbConfig.ruby, File.join(copy(FIXTURE), RUBY)], &:read)
  end

  def stays
    before = [file(RUBY), file(SIG)]
    assert_equal "child\n", result
    status, lines, = tydy("rename", "Owner#label", "title", "--write", fixture: FIXTURE)
    assert_equal "child\n", result
    assert_equal 1, status, lines.inspect
    assert_includes kind(lines, "blocker").map { _1["reason"] }.join, "Labels"
    assert_equal before, [file(RUBY), file(SIG)]
  end

  def test_include
    child
    stays
  end

  def test_prepend
    child(mix: "prepend")
    stays
  end

  def test_the_signature_omits_the_include
    child(declared: false)
    stays
  end

  def test_an_override_that_calls_super_can_reach_the_mixin
    child
    File.write(File.join(@copy, RUBY), file(RUBY).sub("include Labels", "include Labels\n  def label = super"))
    File.write(File.join(@copy, SIG), file(SIG).sub("include Labels", "include Labels\n  def label: () -> String"))
    status, lines, = tydy("rename", "Owner#label", "title", "--write", fixture: FIXTURE)
    assert_equal 0, status, lines.inspect
    assert_equal "child\n", result
  end

  def test_a_symbol_call_on_an_array_of_a_union
    child
    File.write(File.join(@copy, RUBY), file(RUBY)
      .sub("show(owner) = owner.label", "show(items) = items.map(&:label)")
      .sub("show(Child.new)", "show([Child.new])") + "class Other < Owner\nend\n")
    File.write(File.join(@copy, SIG), file(SIG)
      .sub("(::Owner) -> String", "(Array[Owner | Other]) -> Array[String]") + "class Other < Owner\nend\n")
    stays
  end

  def test_a_mixin_behind_another_mixin
    child
    [RUBY, SIG].each do |path|
      File.write(File.join(@copy, path), file(path).sub("class Child < Owner\n  include Labels",
        "module Wrapper\n  include Labels\nend\nclass Child < Owner\n  include Wrapper"))
    end
    stays
  end

  def test_a_nested_include_missing_from_rbs
    child(declared: false)
    File.write(File.join(@copy, RUBY), file(RUBY).sub("class Child < Owner\n  include Labels",
      "module Wrapper\n  include Labels\nend\nclass Child < Owner\n  include Wrapper"))
    File.write(File.join(@copy, SIG), file(SIG).sub("class Child < Owner",
      "module Wrapper\nend\nclass Child < Owner\n  include Wrapper"))
    stays
  end

  def test_a_class_eval_include_missing_from_rbs
    child(declared: false)
    File.write(File.join(@copy, RUBY), file(RUBY).sub("  include Labels\nend", "end\nChild.class_eval { include Labels }"))
    stays
  end

  def test_an_instance_eval_include_missing_from_rbs
    child(declared: false)
    File.write(File.join(@copy, RUBY), file(RUBY).sub("  include Labels\nend", "end\nChild.instance_eval { include Labels }"))
    stays
  end

  def test_a_helper_can_run_its_block_with_a_different_self
    child(declared: false)
    code = "end\ndef install(&block) = Child.instance_exec(&block)\ninstall { include Labels }"
    File.write(File.join(@copy, RUBY), file(RUBY).sub("  include Labels\nend", code))
    stays
  end

  def test_an_omitted_wrapper_and_prepend
    child(declared: false)
    File.write(File.join(@copy, RUBY), file(RUBY).sub("class Child < Owner\n  include Labels",
      "module Wrapper\n  prepend Labels\nend\nclass Child < Owner\n  include Wrapper"))
    File.write(File.join(@copy, SIG), file(SIG) + "module Wrapper\nend\n")
    stays
  end

  def test_a_local_holding_the_subclass
    child(declared: false)
    File.write(File.join(@copy, RUBY), file(RUBY).sub("  include Labels\nend", "end\nc = Child\nc.include Labels"))
    stays
  end

  def test_a_class_method_that_installs_the_mixin
    child(declared: false)
    File.write(File.join(@copy, RUBY), file(RUBY).sub("  include Labels", "  def self.install\n    include Labels\n  end\n  install"))
    File.write(File.join(@copy, SIG), file(SIG).sub("class Child < Owner", "class Child < Owner\n  def self.install: () -> untyped"))
    stays
  end

  def test_an_alias_of_the_subclass
    child(declared: false)
    File.write(File.join(@copy, RUBY), file(RUBY).sub("class Child < Owner\n  include Labels\nend", "Alt = Child = Class.new(Owner)\nAlt.include Labels"))
    File.write(File.join(@copy, SIG), file(SIG) + "class Alt = Child\n")
    stays
  end

  def test_prepend_on_the_parent_missing_from_rbs
    child(declared: false)
    File.write(File.join(@copy, RUBY), file(RUBY).sub("class Child < Owner\n  include Labels", "Owner.prepend Labels\nclass Child < Owner"))
    stays
  end

  def test_an_unrelated_mixin_does_not_block_a_rename
    child(name: "other")
    status, lines, = tydy("rename", "Owner#label", "title", "--write", fixture: FIXTURE)
    assert_equal 0, status, lines.inspect
    assert_equal "owner\n", result
  end
end
