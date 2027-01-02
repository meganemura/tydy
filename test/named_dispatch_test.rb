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

  # `extra` stands beside a send whose receiver the checker knows.
  def send_beside(extra, path: "lib/extra.rb")
    relay("send", declaration: false, definition: "")
    FileUtils.mkdir_p(File.dirname(File.join(@copy, path)))
    File.write(File.join(@copy, path), extra)
    status, rows, = tydy("rename", "Carton#parcel_cost", "delivery_price", "--write")
    [status, kind(rows, "blocker").map { _1.fetch("reason") }, rows]
  end

  # None of these can give a class a method named send.
  {
    "a word in a text" => 'RELAY = "https://example.com/send/abc"',
    "a click on a button" => "class Page\n  def leave = click_on(\"send\")\nend",
    "an option named method" => "class Page\n  def form = button(method: :post)\nend",
    "a name that every caller writes" => <<~RUBY
      class Page
        def self.fetch_part(rows, side, size) = rows.public_send(side, size)
        def head(rows) = Page.fetch_part(rows, :first, 2)
        def tail(rows) = Page.fetch_part(rows, :last, 2)
      end
    RUBY
  }.each do |what, text|
    define_method("test_#{what.tr(" ", "_")}_replaces_no_send") do
      status, blocked, rows = send_beside(text)
      assert_equal [0, []], [status, blocked], rows.inspect
      assert_includes file("lib/dispatch.rb"), "Carton.new.send(:delivery_price)"
    end
  end

  # Each of these gives Carton a send that answers with its own price.
  {
    "a def in a text that runs" => "Carton.class_eval(\"def send(key) = 9\")",
    "a macro that is handed the name" => "class Module\n  def relay(name) = define_method(name) { |key| 9 }\nend\nCarton.relay(:send)",
    "a macro that is handed the name as a string" => "class Module\n  def relay(name) = define_method(name) { |key| 9 }\nend\nCarton.relay(\"send\")",
    "a caller that writes the definer" => <<~RUBY,
      class Page
        def self.fetch_part(rows, side, size) = rows.public_send(side, size) { |key| 9 }
        def head = Page.fetch_part(Carton, :define_method, %w[se nd].join)
      end
    RUBY
    "a caller that hands a name on" => <<~RUBY,
      class Page
        def self.fetch_part(rows, side, size) = rows.public_send(side, size)
        def head(rows, side) = Page.fetch_part(rows, side, 2)
      end
    RUBY
    "a click of the project" => "class Module\n  def click_on(name) = attr_reader(name)\nend\nCarton.click_on(\"send\")",
    "an attribute of the name" => "class Carton\n  attr_reader :send\nend",
    "a text that spells a macro" => "MACRO = \"attr_reader :send\""
  }.each do |what, text|
    define_method("test_#{what.tr(" ", "_")}_can_replace_send") do
      status, blocked, rows = send_beside(text)
      assert_equal 1, status, rows.inspect
      assert blocked.any? { _1.include?("by a literal") }, rows.inspect
    end
  end

  def test_a_button_named_send_in_a_template_replaces_no_send
    status, blocked, rows = send_beside("<%= form.button name: \"send\" %>\n", path: "views/new.html.erb")
    assert_equal [0, []], [status, blocked], rows.inspect
  end

  def test_a_template_can_replace_send
    status, blocked, rows = send_beside("<% Carton.define_method(:send) { |key| 9 } %>\n", path: "views/new.html.erb")
    assert_equal 1, status, rows.inspect
    assert blocked.any? { _1.include?("by a literal") }, rows.inspect
  end

  # A record that is not saved is its class and an interface at once.
  def test_a_send_on_an_object_that_is_also_an_interface
    relay("send", declaration: false, definition: "")
    sig = File.join(@copy, "sig/dispatch.rbs")
    File.write(sig, File.read(sig).sub("class Carton\n", "class Carton\n  interface _Flat\n    def flat?: () -> bool\n  end\n  def self.flat: () -> (Carton & Carton::_Flat)\n"))
    ruby = File.join(@copy, "lib/dispatch.rb")
    File.write(ruby, File.read(ruby).sub("Carton.new.send", "Carton.flat.send").sub("class Carton\n", "class Carton\n  def self.flat = new\n"))
    status, rows, = tydy("rename", "Carton#parcel_cost", "delivery_price", "--write")
    assert_equal 0, status, rows.inspect
    assert_includes file("lib/dispatch.rb"), "Carton.flat.send(:delivery_price)"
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
