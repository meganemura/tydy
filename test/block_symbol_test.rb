# frozen_string_literal: true

# `&:name` and `try(:name)` send a name that the checker does not record.
require "test_helper"

class BlockSymbolTest < Minitest::Test
  include FixtureProject

  # Simulate the library at runtime. The checked project sees its RBS.
  LIBRARY = <<~CODE
    class Object
      def try(name, *args) = respond_to?(name) ? public_send(name, *args) : nil
    end

    class NilClass
      def try(name, *args) = nil
    end
  CODE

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
    out, status = Open3.capture2e(RbConfig.ruby, "-r./lib/desk.rb", "-e", "#{LIBRARY}\np Desk.new.go(#{items}, [Bill.new], [Item.new, Bill.new], #{items}, Gift.new, nil, [#{items}])", chdir: @copy)
    assert status.success?, "#{body} #{out}"
    out
  end

  def test_an_array_subclass_can_map_over_different_objects
    body = "items.map(&:total)"
    plan(body, "refs", "Item#total")
    source = file("lib/desk.rb") + <<~RUBY
      class Special < Array
        def map
          [yield(Bill.new)]
        end
      end
    RUBY
    File.write(File.join(@copy, "lib/desk.rb"), source)
    declaration = "class Special < Array[Item]\n  def map: () { (Bill) -> Integer } -> Array[Integer]\nend\n"
    [SIG, SIG + declaration].each do |sig|
      File.write(File.join(@copy, "sig/desk.rbs"), sig)
      run = lambda do
        out, status = Open3.capture2e(RbConfig.ruby, "-r./lib/desk.rb", "-e",
          "p Desk.new.go(Special.new, [], [], [], Item.new, nil, [])", chdir: @copy)
        assert status.success?, out
        assert_equal "[5]\n", out
      end
      run.call
      status, rows, = tydy("rename", "Item#total", "amount", "--strict", "--write")
      assert_equal 1, status, rows.inspect
      assert_equal source, file("lib/desk.rb")
      assert_equal sig, file("sig/desk.rbs")
      run.call
    end
    File.write(File.join(@copy, "lib/desk.rb"), RUBY.sub("BODY", body))
    status, rows, = tydy("rename", "Item#total", "amount", "--strict", "--write")
    assert_equal 1, status, rows.inspect
    assert_includes file("lib/desk.rb"), body
  end

  def test_a_subclass_can_yield_an_unrelated_object_even_without_a_signature
    ["tap", "then", "yield_self"].each do |iterator|
      body = "one.#{iterator}(&:total).raw"
      plan(body, "refs", "Item#total")
      source = file("lib/desk.rb").sub("class Gift < Item", <<~RUBY.chomp)
        class Gift < Item
          def #{iterator}
            yield Bill.new
            self
          end
      RUBY
      File.write(File.join(@copy, "lib/desk.rb"), source)
      [SIG, SIG.sub("class Gift < Item", "class Gift < Item\n  def #{iterator}: () { (Bill) -> void } -> self")].each do |sig|
        File.write(File.join(@copy, "sig/desk.rbs"), sig)
        before = result(body)
        status, rows, = tydy("rename", "Item#total", "amount", "--strict", "--write")
        assert_equal 1, status, rows.inspect
        assert_equal source, file("lib/desk.rb")
        assert_equal sig, file("sig/desk.rbs")
        assert_equal before, result(body)
      end
    end
  end

  def test_a_library_subclass_can_declare_a_different_yield
    plan("one.tap(&:total).raw", "refs", "Item#total")
    sig = SIG + "class Special < Item\n  def tap: () { (Bill) -> void } -> self\nend\n"
    File.write(File.join(@copy, "sig/desk.rbs"), sig)
    source = file("lib/desk.rb")
    status, rows, = tydy("rename", "Item#total", "amount", "--strict", "--write")
    assert_equal 1, status, rows.inspect
    assert_equal source, file("lib/desk.rb")
    assert_equal sig, file("sig/desk.rbs")
  end

  def test_a_dynamic_override_can_change_the_object_yielded_by_tap
    [
      "define_method(:tap)", "send(:define_method, :tap)", 'send("define_" "method", :tap)',
      "method(:define_method).call(:tap)", "send(:__send__, :define_method, :tap)",
      "class << self\n    alias install define_method\n  end\n  install(:tap)",
      "class << self\n    alias_method :install, :define_method\n  end\n  install(:tap)",
      'send(:method, "define_" "method").call(:tap)'
    ].each do |maker|
      body = "one.tap(&:total).raw"
      plan(body, "refs", "Item#total")
      source = file("lib/desk.rb").sub("class Gift < Item", <<~RUBY.chomp)
        class Gift < Item
          #{maker} { |&block| block.call(Bill.new); self }
      RUBY
      File.write(File.join(@copy, "lib/desk.rb"), source)
      before = result(body)
      status, rows, = tydy("rename", "Item#total", "amount", "--strict", "--write")
      assert_equal 1, status, rows.inspect
      assert_equal source, file("lib/desk.rb")
      assert_equal before, result(body)
    end
  end

  def test_a_symbol_proc_or_evaluated_source_can_install_an_override
    [
      ':define_method.to_proc.call(self, :tap) { |&b| b.call(Bill.new); self }',
      'class_eval("def tap; yield Bill.new; self; end")',
      'send(:module_eval, "def tap; yield Bill.new; self; end")',
      'eval("def tap; yield Bill.new; self; end")'
    ].each do |definition|
      body = "one.tap(&:total).raw"
      plan(body, "refs", "Item#total")
      source = file("lib/desk.rb").sub("class Gift < Item", "class Gift < Item\n  #{definition}")
      File.write(File.join(@copy, "lib/desk.rb"), source)
      assert_equal "3\n", result(body)
      status, rows, = tydy("rename", "Item#total", "amount", "--strict", "--write")
      assert_equal 1, status, rows.inspect
      assert_equal source, file("lib/desk.rb")
      assert_equal SIG, file("sig/desk.rbs")
      assert_equal "3\n", result(body)
    end
  end

  def test_a_project_implementation_can_probe_the_name_on_any_object
    plan("one.try(:total)", "refs", "Item#total")
    source = LIBRARY + file("lib/desk.rb")
    File.write(File.join(@copy, "lib/desk.rb"), source)
    status, rows, = tydy("rename", "Item#total", "amount", "--write")
    assert_equal 1, status, rows.inspect
    assert kind(rows, "blocker").any? { _1["reason"].include?("respond_to? checks") }, rows.inspect
    assert_equal source, file("lib/desk.rb")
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
      refute_match(/(?:items|row|by\(|one)\S*[(:]total/, file("lib/desk.rb").lines.fetch(RUBY.lines.index { _1.strip == "BODY" }), body)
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
