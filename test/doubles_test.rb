# frozen_string_literal: true

require "test_helper"

# A Mocha double names a method by a literal. It is a place of the rename
# only when the checker says the call reaches Mocha's own declaration and
# the subject is of one class whose method of that name is in the family.
class DoublesTest < Minitest::Test
  include FixtureProject

  def assert_shadow_refused(extra, target, replacement)
    path = File.join(copy("doubles"), "lib/lamp.rb")
    original = File.read(path).sub(/  def strays.*\z/m, "end\n") + extra + "\n"
    File.write(path, original)
    status, rows, = tydy("rename", target, replacement, "--write", fixture: "doubles")
    assert_equal 1, status, rows.inspect
    assert_equal original, file("lib/lamp.rb")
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
