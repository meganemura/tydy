# frozen_string_literal: true

require "test_helper"
require "open3"

# A Mocha double names a method by a literal. It is a place of the rename
# only when the checker says the call reaches Mocha's own declaration and
# the subject is of one class whose method of that name is in the family.
class DoublesTest < Minitest::Test
  include FixtureProject

  def cleanup_case(body, extra: "")
    path = File.join(copy("doubles"), "lib/lamp.rb")
    source = File.read(path).sub(/  def strays.*\z/m, "end\n").sub("    Lamp.stubs(:make)", "    #{body}") + extra
    File.write(path, source)
    status, rows, = tydy("rename", "Lamp#glow", "shine", "--strict", "--write", fixture: "doubles")
    [status, rows, source]
  end

  def test_a_discarded_unstub_tracks_the_proxy
    status, rows, = cleanup_case("Lamp.any_instance.unstub(:glow); nil")
    assert_equal 0, status, rows.inspect
    assert_includes file("lib/lamp.rb"), "Lamp.any_instance.stubs(:shine)"
    assert_includes file("lib/lamp.rb"), "Lamp.any_instance.unstub(:shine)"
  end

  def assert_cleanup_refused(body, extra: "")
    status, rows, source = cleanup_case(body, extra:)
    assert_equal 1, status, rows.inspect
    assert_equal source, file("lib/lamp.rb")
    assert_equal original("sig/lamp.rbs", fixture: "doubles"), file("sig/lamp.rbs")
  end

  def test_a_returned_unstub_exposes_the_selector
    assert_cleanup_refused("Lamp.any_instance.unstub(:glow)")
  end

  def test_an_assigned_unstub_exposes_the_selector
    assert_cleanup_refused("names = Lamp.any_instance.unstub(:glow); names")
  end

  def test_an_unstub_needs_the_correct_subject
    assert_cleanup_refused("Torch.any_instance.unstub(:glow); nil")
  end

  def test_a_computed_accessor_can_replace_the_proxy_factory
    assert_cleanup_refused("Lamp.any_instance.unstub(:glow); nil",
      extra: "class << ::Lamp; attr_reader ('any_' + 'instance').to_sym; end\n")
  end

  def test_a_double_cleanup_can_return_several_names
    assert_cleanup_refused("Lamp.any_instance.unstub(:glow, :other); nil")
  end

  def test_a_saved_proxy_can_be_for_another_class
    assert_cleanup_refused("proxy = Lamp.any_instance; proxy.unstub(:glow); nil")
  end

  def test_a_reflective_write_can_redirect_the_cleanup
    assert_cleanup_refused("LampTest.send(:const_set, :Lamp, Torch); Lamp.any_instance.unstub(:glow); nil")
  end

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

  def test_a_method_of_an_extended_module_is_followed_by_name
    %w[stubs send].each do |dispatch|
      status, rows, source = extension_double("Tools#paint", dispatch: dispatch)
      assert_equal 0, status, rows.inspect
      assert_equal source.sub("def paint", "def tint").sub("(:paint)", "(:tint)"), file("lib/extension.rb")
    end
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

  def test_computed_evaluation_can_replace_the_double_and_expose_the_selector
    path = File.join(copy("doubles"), "lib/lamp.rb")
    source = File.read(path).sub(/  def strays.*\z/m, "end\n")
      .lines.reject { |line| line.match?(/lamp\.expects|Lamp\.any_instance|lit\.stubs|Lamp\.stubs/) }.join
    source << <<~RUBY
      Lamp.public_send("class_" "eval", "def stubs(name) = name")
    RUBY
    File.write(path, source)
    invoke = lambda do
      out, status = Open3.capture2e(RbConfig.ruby, "-r./lib/lamp.rb", "-e", "p LampTest.new.doubles(Lamp.new, nil)", chdir: @copy)
      assert status.success?, out
      assert_equal ":glow\n", out
    end
    invoke.call
    status, rows, = tydy("rename", "Lamp#glow", "shine", "--strict", "--write", fixture: "doubles")
    assert_equal 1, status, rows.inspect
    assert_equal source, file("lib/lamp.rb")
    assert_equal original("sig/lamp.rbs", fixture: "doubles"), file("sig/lamp.rbs")
    invoke.call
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
