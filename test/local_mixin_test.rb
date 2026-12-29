# frozen_string_literal: true

require_relative "test_helper"

# A pair of commands mix a helper into Object. A call on Owner | nil
# can rely on nil raising only for names outside the helper's methods.
class LocalMixinTest < Minitest::Test
  include FixtureProject

  FILE = "script/packing.rb"
  TOOLS = <<~RUBY
    module PackingTools
      ROOT = File.expand_path("..", __dir__)
      BOX = File.join(ROOT, "box")
      def parcel_count = 1
    end
  RUBY
  USE = "require_relative \"packing\"\ninclude PackingTools\n"

  def example(tools = TOOLS, first: USE, extra: nil)
    copy("nil_union")
    FileUtils.mkdir_p(File.join(@copy, "script"))
    File.write(File.join(@copy, FILE), tools)
    File.write(File.join(@copy, "script/list.rb"), first)
    File.write(File.join(@copy, "script/prepare.rb"), USE)
    File.write(File.join(@copy, "script/extra.rb"), extra) if extra
  end

  def rename(name = "title")
    tydy("rename", "Owner#label", name, "--write", fixture: "nil_union")
  end

  def refused(name = "title")
    before = [file("lib/shelf.rb"), file("sig/shelf.rbs")]
    status, rows, = rename(name)
    assert_equal 1, status, rows.inspect
    assert_equal "refused", rows.last.dig("result", "verdict")
    assert_equal before, [file("lib/shelf.rb"), file("sig/shelf.rbs")]
  end

  def test_an_existing_method_on_nil
    example(TOOLS.sub("parcel_count", "label"))
    refused
  end

  def test_the_new_name_on_nil
    example
    refused("parcel_count")
  end

  def test_an_included_hook
    example(TOOLS.sub("def parcel_count = 1", "def self.included(base) = base.include(Labels)"))
    refused
  end

  def test_a_second_file_can_add_a_method
    example(extra: "module PackingTools; def label = 'parcel'; end")
    refused
  end

  def test_a_nested_definition
    example(TOOLS.sub("def parcel_count = 1", "def parcel_count; def label = 4; 1; end"))
    refused
  end

  def test_a_computed_definition
    example(TOOLS.sub("def parcel_count = 1", "define_method(ENV.fetch('METHOD')) { 4 }"))
    refused
  end

  def test_the_module_can_escape_through_a_lookup
    example(extra: "Object.const_get(ENV.fetch('TOOLS')).include(Labels)")
    refused
  end

  def test_does_not_assume_another_file_was_loaded
    example(first: "include PackingTools\n")
    refused
  end

  def test_a_second_mixin_can_be_reached_by_a_name
    example(extra: "type.constantize.include(Labels)")
    refused
  end

  def test_a_dynamic_constant_that_escapes
    example(extra: "lookup = type.constantize")
    refused
  end

  def test_a_module_can_receive_the_message_after_a_lookup
    example(extra: <<~RUBY)
      class Module
        def lookup_token(value) = include(Labels)
      end
      type.constantize.lookup_token(value)
    RUBY
    refused
  end

  def test_a_lookup_that_raises_on_a_plain_module
    example(extra: "def lookup(type, value) = type.constantize.lookup_token(value)")
    status, rows, = rename
    assert_equal 0, status, rows.inspect
    assert_includes file("lib/shelf.rb"), "shelf.owner.title"
  end

  def test_a_plain_module_with_its_own_names
    example
    status, rows, = rename
    assert_equal 0, status, rows.inspect
    assert_includes file("lib/shelf.rb"), "shelf.owner.title"
    assert_equal TOOLS, file(FILE)
  end
end
