# frozen_string_literal: true

require "test_helper"
require "open3"

class NamedDispatchTest < Minitest::Test
  include FixtureProject

  def label(source = 'click_on "send"', extra: "", owner: "Capybara::DSL")
    relay("send", declaration: false, definition: "")
    Dir.mkdir(File.join(@copy, "test")) unless Dir.exist?(File.join(@copy, "test"))
    File.write(File.join(@copy, "Steepfile"), original("Steepfile").sub('check "lib"', 'check "lib", "test"'))
    File.write(File.join(@copy, "test/check.rb"), <<~RUBY)
      class FormTest
        include #{owner}
        def run
          #{source}
        end
      end
      #{extra}
    RUBY
    File.write(File.join(@copy, "sig/form.rbs"), <<~RBS)
      module Capybara
        module DSL
          def click_on: (String) -> void
        end
      end
      class IndexCard
      end
      module Other
        def click_on: (String) -> void
      end
      class FormTest
        include #{owner}
        def run: () -> void
      end
    RBS
  end

  def test_a_typed_button_label_is_not_a_replacement_for_send
    label(extra: "class IndexCard; private; def page = 1; end")
    assert_equal "[500, \"send\"]", run_example
    before = file("test/check.rb")
    status, rows, = tydy("rename", "Carton#parcel_cost", "delivery_price", "--write")
    assert_equal 0, status, rows.inspect
    assert_includes file("lib/dispatch.rb"), "Carton.new.send(:delivery_price)"
    assert_equal before, file("test/check.rb")
    assert_equal "[500, \"send\"]", run_example
  end

  def run_example
    program = <<~RUBY_CODE
      module Capybara::DSL
        def click_on(text) = text
      end
      require_relative "lib/dispatch"
      require_relative "test/check"
      print [DispatchDesk.new.price, FormTest.new.run].inspect
    RUBY_CODE
    output, result = Open3.capture2e(RbConfig.ruby, "-e", "module Capybara; end\n" + program, chdir: @copy)
    assert result.success?, output
    output
  end

  def test_an_included_module_can_replace_page
    label(extra: "module Other; def page = Pouch.new; end; class FormTest; include Other; end")
    keeps_both_files
  end

  def test_an_attribute_can_replace_the_click
    label(extra: 'class FormTest; attr_reader("click_" + "on"); end')
    keeps_both_files
  end

  def test_string_evaluation_may_change_the_dsl
    label(extra: 'FormTest.class_eval("def page = nil")')
    keeps_both_files
  end

  def test_the_same_spelling_on_another_dsl_is_unknown
    label(owner: "Other")
    keeps_both_files
  end

  def test_the_application_can_replace_the_click
    label(extra: "class FormTest; def click_on(name) = Carton.define_method(name) { |k| Pouch.new.public_send(k) }; end")
    keeps_both_files
  end

  def test_the_application_can_replace_the_session
    label(extra: "class FormTest; def page = Pouch.new; end")
    keeps_both_files
  end

  def test_an_alias_can_replace_page
    label(extra: "class FormTest; def widget = Pouch.new; alias page widget; end")
    keeps_both_files
  end

  def test_a_constant_can_replace_the_dsl
    label(extra: "Capybara::DSL = Other")
    keeps_both_files
  end

  def test_an_indirect_reader_can_route_a_label_to_a_delegator
    label(extra: <<~RUBY_CODE)
      class Carton
        extend Forwardable
        def pouch = Pouch.new
      end
      class FormTest
        send(:attr_reader, :page)
        def initialize
          @page = Widget.new
        end
      end
      class Widget
        def method_missing(action, name)
          Carton.def_delegator :pouch, :public_send, name
        end
      end
    RUBY_CODE
    keeps_both_files
  end

  def test_an_indirect_reader_alone_is_enough_to_refuse
    label(extra: 'class FormTest; send(:attr_reader, "page"); end')
    keeps_both_files
  end

  def test_a_computed_reader_cannot_be_excluded
    label(extra: 'class FormTest; public_send("attr_" + "reader", "pa" + "ge"); end')
    keeps_both_files
  end

  def test_a_second_use_of_the_string_still_counts
    label('click_on "send"; keep = "send"')
    keeps_both_files
  end

  def test_a_block_can_change_the_meaning_of_a_click
    label('click_on("send") { 42 }')
    keeps_both_files
  end

  def relay(name, declaration: true, definition: nil)
    copy
    value = name == "method" ? "Pouch.new.method(key)" : "Pouch.new.public_send(key)"
    definition ||= "def #{name}(key) = #{value}"
    File.write(File.join(@copy, "lib/dispatch.rb"), <<~RUBY)
      class Pouch
        def parcel_cost = 200
      end
      class Carton
        def parcel_cost = 500
        #{definition}
      end
      class DispatchDesk
        def price = Carton.new.#{name}(:parcel_cost)#{".call" if name == "method"}
      end
    RUBY
    File.write(File.join(@copy, "sig/dispatch.rbs"), <<~RBS)
      class Pouch
        def parcel_cost: () -> Integer
      end
      class Carton
        def parcel_cost: () -> Integer
        #{"def #{name}: (Symbol) -> #{name == "method" ? "Method" : "Integer"}" if declaration}
      end
      class DispatchDesk
        def price: () -> Integer
      end
    RBS
  end

  def keeps_both_files
    before = [file("lib/dispatch.rb"), file("sig/dispatch.rbs")]
    status, rows, = tydy("rename", "Carton#parcel_cost", "delivery_price", "--write")
    assert_equal 1, status, rows.inspect
    assert_equal before, [file("lib/dispatch.rb"), file("sig/dispatch.rbs")]
    assert_includes kind(rows, "blocker").first.fetch("reason"), "by a literal"
  end

  %w[send public_send __send__ method].each do |name|
    define_method("test_a_replacement_of_#{name}_can_forward_to_a_pouch") do
      relay(name)
      keeps_both_files
    end
  end

  def test_ruby_can_supply_a_replacement_that_the_signature_omits
    relay("send", declaration: false)
    keeps_both_files
  end

  def test_escaped_replacement
    relay("send", declaration: false, definition: 'define_method("se\\x6ed") { |key| Pouch.new.public_send(key) }')
    keeps_both_files
  end

  def test_a_replacement_can_compute_its_name
    relay("send", declaration: false, definition: 'define_method([:se, :nd].join) { |key| Pouch.new.public_send(key) }')
    keeps_both_files
  end

  def test_the_original_dispatch_can_still_be_edited
    relay("send", declaration: false, definition: "")
    status, rows, = tydy("rename", "Carton#parcel_cost", "delivery_price", "--write")
    assert_equal 0, status, rows.inspect
    assert_includes file("lib/dispatch.rb"), "Carton.new.send(:delivery_price)"
  end
end
