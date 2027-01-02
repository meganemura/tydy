# frozen_string_literal: true

require "test_helper"
require "open3"

class NamedDispatchTest < Minitest::Test
  include FixtureProject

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
    assert kind(rows, "blocker").any? { _1.fetch("reason").include?("by a literal") }, rows.inspect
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

  def test_a_hash_key_can_name_an_installer
    relay("send", declaration: false, definition: <<~RUBY)
      operation = { define_method: true }.keys.first
      __send__(operation, [:se, :nd].join) { |key| key }
    RUBY
    keeps_both_files
  end

  def test_a_captured_installer_can_replace_send
    relay("send", declaration: false, definition: 'method("define_method").call([:se, :nd].join) { |key| key }')
    keeps_both_files
  end

  def test_a_reflective_alias_can_replace_send
    relay("send", declaration: false, definition: <<~RUBY)
      def echo(key) = key
      __send__(:alias_method, [:se, :nd].join, :echo)
    RUBY
    keeps_both_files
  end

  def test_an_indirect_singleton_definition_can_replace_send
    relay("send", declaration: false, definition: <<~RUBY)
      def initialize
        __send__(:define_singleton_method, [:se, :nd].join) { |key| key }
      end
    RUBY
    keeps_both_files
  end

  def test_a_reflective_definition_can_replace_send
    relay("send", declaration: false, definition: '__send__(:define_method, [:se, :nd].join) { |key| key }')
    keeps_both_files
  end

  def test_evaluated_ruby_can_replace_a_dispatcher_without_a_signature
    [
      'class_eval("def send(key) = Pouch.new.public_send(key)")',
      'module_eval("def send(key) = Pouch.new.public_send(key)")',
      'eval("def send(key) = Pouch.new.public_send(key)")',
      'send(:__send__, :class_eval, "def send(key) = Pouch.new.public_send(key)")',
      'method(:class_eval).call("def send(key) = Pouch.new.public_send(key)")'
    ].each do |definition|
      relay("send", declaration: false, definition: definition)
      before = [file("lib/dispatch.rb"), file("sig/dispatch.rbs")]
      invoke = lambda do
        out, status = Open3.capture2e(RbConfig.ruby, "-r./lib/dispatch.rb", "-e", "p DispatchDesk.new.price", chdir: @copy)
        assert status.success?, out
        assert_equal "200\n", out
      end
      invoke.call
      status, rows, = tydy("rename", "Carton#parcel_cost", "delivery_price", "--strict", "--write")
      assert_equal 1, status, rows.inspect
      assert_equal before, [file("lib/dispatch.rb"), file("sig/dispatch.rbs")]
      invoke.call
    end
  end

  def test_the_original_dispatch_can_still_be_edited
    relay("send", declaration: false, definition: "")
    status, rows, = tydy("rename", "Carton#parcel_cost", "delivery_price", "--write")
    assert_equal 0, status, rows.inspect
    assert_includes file("lib/dispatch.rb"), "Carton.new.send(:delivery_price)"
  end
end
