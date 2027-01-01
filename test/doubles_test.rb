# frozen_string_literal: true

require "test_helper"

# A Mocha double names a method by a literal. It is a place of the rename
# only when the checker says the call reaches Mocha's own declaration and
# the subject is of one class whose method of that name is in the family.
class DoublesTest < Minitest::Test
  include FixtureProject

  def extension_double(target, dispatch: "stubs")
    root = copy("doubles")
    path = File.join(root, "lib/extension.rb")
    source = <<~RUBY
      module Tools
        def self.paint = :tools
        def paint = :brush
      end

      class Brush
        extend Tools
      end

      class Check
        def exercise
          Brush.#{dispatch}(:paint)
        end
      end
    RUBY
    File.write(path, source)
    File.write(File.join(root, "sig/extension.rbs"), <<~RBS)
      module Tools
        def self.paint: () -> Symbol
        def paint: () -> Symbol
      end
      class Brush
        extend Tools
      end
      class Check
        def exercise: () -> untyped
      end
    RBS
    status, rows, = tydy("rename", target, "tint", "--write", fixture: "doubles")
    [status, rows, source]
  end

  def test_an_extension_is_not_a_module_singleton
    status, rows, source = extension_double("Tools.paint")
    assert_equal 1, status, rows.inspect
    assert_equal source, file("lib/extension.rb")
  end

  def test_a_send_to_an_extension_is_not_a_module_singleton
    status, rows, source = extension_double("Tools.paint", dispatch: "send")
    assert_equal 1, status, rows.inspect
    assert_equal source, file("lib/extension.rb")
  end

  def assert_shadow_refused(extra, target, replacement, only: nil)
    path = File.join(copy("doubles"), "lib/lamp.rb")
    original = File.read(path).sub(/  def strays.*\z/m, "end\n") + extra + "\n"
    original = original.lines.reject { |line| line.include?(":glow") && !line.include?(only) }.join if only
    File.write(path, original)
    status, rows, = tydy("rename", target, replacement, "--write", fixture: "doubles")
    assert_equal 1, status, rows.inspect
    assert_equal original, file("lib/lamp.rb")
  end

  def test_a_project_method_can_redirect_the_proxy
    assert_shadow_refused("def Lamp.any_instance = Torch.any_instance", "Lamp#glow", "shine", only: "any_instance")
  end

  def test_a_project_method_can_interpret_the_selector_as_data
    assert_shadow_refused("Lamp.class_eval do; def stubs(name) = name; end", "Lamp#glow", "shine", only: "lamp.stubs")
  end

  def test_a_project_expectation_can_interpret_the_selector_as_data
    assert_shadow_refused("Lamp.class_eval do; def expects(name) = name; end", "Lamp#glow", "shine", only: "lamp.expects")
  end

  def test_an_alias_can_redirect_the_proxy
    assert_shadow_refused("class << Lamp; def other = Torch.any_instance; alias any_instance other; end", "Lamp#glow", "shine", only: "any_instance")
  end

  def test_a_shadow_can_redirect_any_instance
    assert_shadow_refused("LampTest::Lamp = Torch", "Lamp#glow", "shine")
  end

  def test_a_shadow_can_redirect_a_class_double
    assert_shadow_refused("class LampTest; Lamp = Torch; end", "Lamp.make", "build")
  end

  def test_a_nested_class_can_shadow_the_subject
    assert_shadow_refused("class LampTest::Lamp; end", "Lamp#glow", "shine")
  end

  def test_spaces_in_a_nested_declaration_do_not_hide_a_shadow
    assert_shadow_refused("class LampTest:: Lamp < Torch; end", "Lamp#glow", "shine", only: "any_instance")
  end

  def test_a_shadow_of_a_class_in_an_intersection
    assert_shadow_refused("LampTest::Lamp = Torch", "Lamp#glow", "shine", only: "lit.stubs")
  end

  def test_an_unparsed_file_can_hide_a_shadow
    root = copy("doubles")
    File.write(File.join(root, "unread.rb"), "class X::; end\n")
    original = file("lib/lamp.rb")
    status, rows, = tydy("rename", "Lamp.make", "build", "--write", fixture: "doubles")
    assert_equal 1, status, rows.inspect
    assert_equal original, file("lib/lamp.rb")
  end

  def test_const_set_can_redirect_the_double
    assert_shadow_refused("LampTest.const_set(:Lamp, Torch)", "Lamp.make", "build")
  end

  def test_renames_the_literal_of_a_double_on_a_typed_subject
    status, lines, = tydy("rename", "Lamp#glow", "shine", "--write", fixture: "doubles")

    assert_equal 1, status, lines.inspect
    assert_equal [22, 23, 24, 25], kind(lines, "edit").select { _1["kind"] == "test double" }.map { _1["line"] }
    assert_equal [[30, "stubs(:glow) names the method by a literal"], [31, "stubs(:glow) names the method by a literal"],
                  [32, "stubs(:glow) names the method by a literal"], [33, "stubs(:glow) names the method by a literal"]],
      kind(lines, "blocker").map { [_1["line"], _1["reason"]] }
    assert_equal original("lib/lamp.rb", fixture: "doubles"), file("lib/lamp.rb")
  end

  def test_renames_a_class_method_that_a_double_replaces
    status, lines, = tydy("rename", "Lamp.make", "build", "--write", fixture: "doubles")

    assert_equal 0, status, lines.inspect
    assert_includes file("lib/lamp.rb"), "Lamp.stubs(:build)"
    assert_includes file("lib/lamp.rb"), "def self.build"
  end

  def test_a_double_that_reaches_no_declaration_of_mocha_stays_a_blocker
    copy("doubles")
    FileUtils.rm(File.join(@copy, "sig/mocha.rbs"))
    File.write(File.join(@copy, "sig/stubs.rbs"), <<~RBS)
      class Object
        def stubs: (untyped) -> untyped
      end
    RBS
    status, lines, = tydy("rename", "Lamp.make", "build", fixture: "doubles")

    assert_equal 1, status, lines.inspect
    assert_equal [[26, "stubs(:make) names the method by a literal"]], kind(lines, "blocker").map { [_1["line"], _1["reason"]] }
  end
end
