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

  # A helper written as a plain module can inherit an include hook.
  def inherited(text)
    example
    File.open(File.join(@copy, "lib/shelf.rb"), "a") do |io|
      io.puts "\nmodule Labels\n  def label = 'fallback'\nend"
      io.puts text.sub("base.include(Labels)", 'base.include(Labels) if base == Object && name.start_with?("Pack")')
    end
    File.open(File.join(@copy, "sig/shelf.rbs"), "a") { _1.puts "\nmodule Labels\n  def label: () -> String\nend" }
    refused
  end

  def test_inherited_notification_defined_with_a_symbol
    inherited("class Module; define_method(:included) { |base| base.include(Labels) }; end")
  end

  def test_inherited_notification_spelled_with_an_escape
    inherited('class Module; define_method(:"includ\x65d") { |base| base.include(Labels) }; end')
  end

  def test_inherited_notification_named_at_run_time
    inherited('class Module; define_method(["incl", "uded"].join) { |base| base.include(Labels) }; end')
  end

  def test_inherited_notification_by_alias
    inherited("class Module; def notice(base) = base.include(Labels); alias included notice; end")
  end

  def test_inherited_notification_from_a_prepended_module
    inherited("module ToolsHook; def included(base) = base.include(Labels); end; Module.prepend(ToolsHook)")
  end

  def test_a_separate_anonymous_module
    example(extra: 'Stamp = Module.new { def size = 5 }')
    status, rows, = rename
    assert_equal 0, status, rows.inspect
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

  def through_module(expr, tools = TOOLS)
    example(tools, first: USE + "#{expr}.include(Labels)\n")
    File.open(File.join(@copy, "lib/shelf.rb"), "a") { _1.puts "\nmodule Labels\n  def label = 'fallback'\nend" }
    File.open(File.join(@copy, "sig/shelf.rbs"), "a") { _1.puts "\nmodule Labels\n  def label: () -> String\nend" }
    refused
  end

  def test_a_mixin_can_be_found_in_the_included_modules
    through_module("Object.included_modules.first")
  end

  def test_a_mixin_can_be_found_in_the_ancestors
    through_module("Object.ancestors[1]")
  end

  def test_an_unbound_method_can_reveal_the_module
    through_module("Object.instance_method(:parcel_count).owner")
  end

  def test_a_bound_method_can_reveal_the_module
    through_module("method(:parcel_count).owner")
  end

  def test_a_method_can_return_its_lexical_module
    through_module("parcel_count", TOOLS.sub("parcel_count = 1", "parcel_count = Module.nesting.first"))
  end

  def test_array_splat_can_give_the_ancestor_lookup_zero_arguments
    through_module("Object.ancestors(*[])[1]")
  end

  def test_a_different_ancestors_method_requires_a_string
    example(extra: 'def empty_list?(item) = item.ancestors("shop").empty?')
    status, rows, = rename
    assert_equal 0, status, rows.inspect
  end

  def test_a_method_name_in_a_lookup_is_a_key
    example(extra: 'def request_name(headers) = headers["method"]')
    status, rows, = rename
    assert_equal 0, status, rows.inspect
  end

  def test_dispatch_to_method_is_different_from_a_lookup
    through_module('send("method", :parcel_count).owner')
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
