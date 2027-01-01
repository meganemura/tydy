# frozen_string_literal: true

require "test_helper"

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

  def union_call(name, other: "Parcel", extra: "")
    copy
    File.write(File.join(@copy, "lib/dispatch.rb"), <<~RUBY)
      class Carton
        def parcel_cost = 500
      end
      class Parcel < Carton
        def parcel_cost = 400
      end
      class Pouch
        def parcel_cost = 200
      end
      #{extra}
      class DispatchDesk
        def price(item) = item.#{name}(:parcel_cost)#{".call" if name == "method"}
      end
    RUBY
    File.write(File.join(@copy, "sig/dispatch.rbs"), <<~RBS)
      class Carton
        def parcel_cost: () -> Integer
      end
      class Parcel < Carton
        def parcel_cost: () -> Integer
      end
      class Pouch
        def parcel_cost: () -> Integer
      end
      class DispatchDesk
        def price: (Carton | #{other}) -> Integer
      end
    RBS
  end

  %w[send __send__].each do |name|
    define_method("test_#{name}_on_a_union_of_related_receivers") do
      union_call(name)
      status, rows, = tydy("rename", "Carton#parcel_cost", "delivery_price", "--write")
      assert_equal 0, status, rows.inspect
      assert_includes file("lib/dispatch.rb"), "#{name}(:delivery_price)"
      output, result = Open3.capture2e(RbConfig.ruby, "-r./lib/dispatch", "-e",
        "p [Carton, Parcel].map { |klass| DispatchDesk.new.price(klass.new) }", chdir: @copy)
      assert result.success?, output
      assert_equal "[500, 400]\n", output
    end
  end

  def test_a_private_override_can_expose_the_name_in_a_public_send_error
    union_call("public_send", extra: "class Parcel; private :parcel_cost; end")
    keeps_both_files
  end

  def test_a_union_keeps_a_method_object_name
    union_call("method")
    keeps_both_files
  end

  def test_a_union_with_an_unrelated_receiver_keeps_the_literal
    union_call("send", other: "Pouch")
    keeps_both_files
  end

  def test_a_union_with_an_undeclared_dispatch_override_keeps_the_literal
    union_call("send", extra: "class Parcel; def send(key) = Pouch.new.public_send(key); end")
    keeps_both_files
  end

  def test_the_original_dispatch_can_still_be_edited
    relay("send", declaration: false, definition: "")
    status, rows, = tydy("rename", "Carton#parcel_cost", "delivery_price", "--write")
    assert_equal 0, status, rows.inspect
    assert_includes file("lib/dispatch.rb"), "Carton.new.send(:delivery_price)"
  end
end
