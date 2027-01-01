# frozen_string_literal: true

# `&:name` and `try(:name)` send a name that the checker does not record.
require "test_helper"

class BlockSymbolTest < Minitest::Test
  include FixtureProject

  RUBY = <<~CODE
    class Item
      def total = 2
      def raw = 3
    end

    class Gift < Item
      def total = 4
    end

    class Bill
      def total = 5
    end

    class Object
      def try(name, *args) = respond_to?(name) ? public_send(name, *args) : nil
    end

    class NilClass
      def try(name, *args) = nil
    end

    class Desk
      def go(items, bills, mixed, open, one, maybe, rows)
        BODY
      end
    end
  CODE

  SIG = <<~CODE
    class Item
      def total: () -> Integer
      def raw: () -> Integer
    end
    class Gift < Item
      def total: () -> Integer
    end
    class Bill
      def total: () -> Integer
    end
    class Object
      def try: (Symbol name, *untyped args) -> untyped
    end
    class NilClass
      def try: (Symbol name, *untyped args) -> nil
    end
    class Desk
      def go: (Array[Item] items, Array[Bill] bills, Array[Item | Bill] mixed, Array[untyped] open, Item one, Item? maybe, Array[Array[Item]] rows) -> untyped
    end
  CODE

  def plan(body, *args)
    FileUtils.rm_rf(@copy) if @copy
    @copy = Dir.mktmpdir("symbol")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
    File.write(File.join(@copy, "lib/desk.rb"), RUBY.sub("BODY", body))
    File.write(File.join(@copy, "sig/desk.rbs"), SIG)
    tydy(*args)
  end

  def result(body)
    items = "[Item.new, Gift.new]"
    out, status = Open3.capture2e(RbConfig.ruby, "-r./lib/desk.rb", "-e", "p Desk.new.go(#{items}, [Bill.new], [Item.new, Bill.new], #{items}, Gift.new, nil, [#{items}])", chdir: @copy)
    assert status.success?, "#{body} #{out}"
    out
  end

  def shelves(second, extra = "")
    plan("items.map(&:total)", "refs", "Item#total")
    ruby = RUBY.sub("BODY", "items.map(&:total)")
    @library = <<~CODE
      class Box
        include Enumerable
        def each = yield Item.new
      end
      class Tray
        include Enumerable
        def each = yield #{second}.new
      end
    CODE
    sig = SIG.sub("Array[Item] items", "(Box | Tray) items") + <<~CODE
      class Box
        include Enumerable[Item]
        def each: () { (Item) -> void } -> untyped
      end
      class Tray
        include Enumerable[#{second}]
        def each: () { (#{second}) -> void } -> untyped
      end
      #{extra}
    CODE
    File.write(File.join(@copy, "lib/desk.rb"), ruby)
    File.write(File.join(@copy, "sig/desk.rbs"), sig)
  end

  def shelf_values
    out, status = Open3.capture2e(RbConfig.ruby, "-r./lib/desk.rb", "-e", @library +
      "[Box.new, Tray.new].each { |x| p Desk.new.go(x, *[nil] * 6) }", chdir: @copy)
    assert status.success?, out
    out
  end

  def test_two_receivers_with_the_same_element
    shelves("Item")
    before = shelf_values
    status, rows, = tydy("rename", "Item#total", "amount", "--write")
    assert_equal 0, status, rows.inspect
    assert_includes file("lib/desk.rb"), "items.map(&:amount)"
    assert_equal before, shelf_values
  end

  def test_same_map_with_distinct_elements
    shelves("Bill")
    before = file("lib/desk.rb")
    status, = tydy("rename", "Item#total", "amount", "--write")
    assert_equal 1, status
    assert_equal before, file("lib/desk.rb")
  end

  def test_an_unsigned_each_can_replace_the_library_method
    shelves("Item")
    File.open(File.join(@copy, "lib/desk.rb"), "a") { _1.puts "class Box; def each = yield Bill.new; end" }
    status, = tydy("rename", "Item#total", "amount", "--write")
    assert_equal 1, status
  end

  def test_an_evaluated_definition_can_change_the_elements
    ['items.instance_eval("def each = yield Bill.new")',
     'Box.class_eval("def each = yield Bill.new")',
     'Box.class_eval("def map = [yield(Bill.new)]")'].each do |change|
      shelves("Item")
      path = File.join(@copy, "lib/desk.rb")
      File.write(path, file("lib/desk.rb").sub("items.map", "#{change}; items.map"))
      before = shelf_values
      status, = tydy("rename", "Item#total", "amount", "--write")
      assert_equal 1, status, change
      assert_equal before, shelf_values
    end
  end

  def test_subclass_with_its_own_map
    shelves("Item", "class Bin < Box\n  def map: () { (Bill) -> Integer } -> Array[Integer]\nend")
    status, = tydy("rename", "Item#total", "amount", "--write")
    assert_equal 1, status
  end


  def test_a_symbol_that_reaches_the_method_is_renamed
    ["items.map(&:total)", "items.sum(&:total)", "items.select(&:raw).map(&:raw).size + items.sort_by(&:total).map(&:total).sum",
     "items.each_with_index.map { |i, _| i }.max_by(&:total).raw", "rows.map { |row| row.map(&:total) }", "rows.first&.map(&:total)",
     "one.try(:total)", "maybe.try(:total)", "[one.try(:total), bills.map(&:total)]", "one.tap(&:total).raw"].each do |body|
      plan(body, "refs", "Item#total")
      before = result(body)
      status, rows, = tydy("rename", "Item#total", "amount", "--write")
      assert_equal 0, status, "#{body} #{rows.inspect}"
      assert_equal before, result(body), body
      refute_match(/(?:items|row|by\(|one)\S*[(:]total/, file("lib/desk.rb").lines[25].to_s, body)
    end
  end

  def test_a_symbol_of_another_class_is_left
    ["bills.map(&:total)", "bills.first.try(:total)"].each do |body|
      status, rows, = plan(body, "rename", "Item#total", "amount", "--write")
      assert_equal 0, status, "#{body} #{rows.inspect}"
      assert_includes file("lib/desk.rb"), body
      refute_includes rows.inspect, "spells the name"
    end
  end

  def test_a_symbol_that_may_reach_another_method_refuses
    ["mixed.map(&:total)", "open.map(&:total)", "items.each_with_index.map(&:total)", "items.inject(&:total)",
     "[one, maybe].map(&:total)", "open.first.try(:total)", "mixed.first.try(:total)"].each do |body|
      status, rows, = plan(body, "rename", "Item#total", "amount")
      assert_equal 1, status, body
      assert_equal 1, kind(rows, "blocker").size, "#{body} #{rows.inspect}"
    end
  end

  def test_a_change_that_a_symbol_cannot_carry_refuses
    [%w[private Bill#total], %w[delete Bill#total], ["keyword", "Bill#total", "x"]].each do |command|
      status, = plan("bills.map(&:total)", *command)
      refute_equal 0, status, command.first
    end
  end
end
