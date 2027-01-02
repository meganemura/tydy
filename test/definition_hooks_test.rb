# frozen_string_literal: true

require "test_helper"
require "open3"

class DefinitionHooksTest < Minitest::Test
  include FixtureProject

  def check_hook(body, hook, target = "Sticker#text", signature = "def text: () -> String")
    copy
    File.write(File.join(@copy, "lib/sticker.rb"), body)
    rbs = "class Sticker\n  #{signature}\nend\n"
    File.write(File.join(@copy, "sig/sticker.rbs"), rbs)
    status, rows, = tydy("rename", target, "caption", "--write")
    assert_equal 1, status, rows.inspect
    assert kind(rows, "blocker").any? { _1["reason"].include?("#{hook} may observe") }, rows.inspect
    assert_equal body, file("lib/sticker.rb")
    assert_equal rbs, file("sig/sticker.rbs")
    out, result = Open3.capture2e(RbConfig.ruby, "-r./lib/sticker.rb", "-e", "p Sticker::SEEN.last", chdir: @copy)
    assert result.success?, out
    assert_equal ":text", out.strip
  end

  def test_a_hook_inherited_from_a_parent
    check_hook(<<~CODE, "method_added")
      class Parent
        SEEN = []
        def self.method_added(name) = SEEN << name
      end
      class Sticker < Parent
        def text = "sale"
      end
    CODE
  end

  def test_a_singleton_hook
    check_hook(<<~CODE, "singleton_method_added", "Sticker.text", "def self.text: () -> String")
      class Sticker
        SEEN = []
        def self.singleton_method_added(name) = SEEN << name
        def self.text = "sale"
      end
    CODE
  end

  def test_a_hook_installed_by_name_sees_an_attribute
    check_hook(<<~CODE, "method_added", "Sticker#text", "attr_reader text: String")
      class Sticker
        SEEN = []
        define_singleton_method(:method_added) { |name| SEEN << name }
        attr_reader :text
      end
    CODE
  end

  def test_a_local_can_supply_a_hook_name
    check_hook(<<~CODE, "a computed method_added or singleton_method_added")
      class Sticker
        SEEN = []
        key = [:method, :added].join("_")
        define_singleton_method(key) { |name| SEEN << name }
        def text = "sale"
      end
    CODE
  end

  def test_a_computed_definition_in_the_singleton_class_still_observes_the_name
    check_hook(<<~CODE, "a computed method_added or singleton_method_added")
      class Sticker
        SEEN = []
        class << self
          key = [:method, :added].join("_")
          define_method(key) { |name| SEEN << name }
        end
        def text = "sale"
      end
    CODE
  end

  def test_an_alias_can_install_a_hook
    check_hook(<<~CODE, "method_added")
      class Sticker
        SEEN = []
        class << self
          def record(name) = SEEN << name
          alias method_added record
        end
        def text = "sale"
      end
    CODE
  end

  def test_a_label_in_documentation_does_not_define_a_hook
    copy
    File.write(File.join(@copy, "lib/sticker.rb"), "LABEL = 'method_added'\n" + original("lib/sticker.rb"))
    status, rows, = tydy("rename", "Sticker#text", "caption", "--write")
    assert_equal 0, status, rows.inspect
    assert_includes file("lib/sticker.rb"), "def caption"
  end

  def test_a_rename_cannot_install_a_hook
    status, rows, = tydy("rename", "Sticker#text", "method_added", "--write")
    assert_equal 1, status, rows.inspect
    assert kind(rows, "blocker").any? { _1["reason"].include?("Ruby definition hook") }, rows.inspect
    assert_equal original("lib/sticker.rb"), file("lib/sticker.rb")
  end
end
