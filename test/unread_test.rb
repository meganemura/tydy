# frozen_string_literal: true

# A test the Steepfile does not check: what its syntax settles, and what not.
require "test_helper"

class UnreadTest < Minitest::Test
  include FixtureProject

  def plan(script, target = "Shop::Item.total")
    FileUtils.rm_rf(@copy) if @copy
    @copy = Dir.mktmpdir("unread")
    %w[lib sig test].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
    File.write(File.join(@copy, "lib/item.rb"), <<~CODE)
      module Shop
        class Item
          def self.total(rows) = rows.size
          def count = 1
        end
        class Bill
          def self.total(rows) = -1
        end
      end
    CODE
    File.write(File.join(@copy, "sig/item.rbs"), <<~CODE)
      module Shop
        class Item
          def self.total: (Array[untyped] rows) -> Integer
          def count: () -> Integer
        end
        class Bill
          def self.total: (Array[untyped] rows) -> Integer
        end
      end
    CODE
    File.write(File.join(@copy, "test/item_test.rb"), script)
    tydy("rename", target, target.include?("#") ? "tally" : "amount", "--write")
  end

  def run_script
    out, status = Open3.capture2e(RbConfig.ruby, "-r./lib/item.rb", "test/item_test.rb", chdir: @copy)
    assert status.success?, out
    out
  end

  def test_a_constant_that_names_one_class_is_followed
    { "p Shop::Item.total([1]), ::Shop::Item.total([]), Shop::Bill.total([1])" => 2,
      "module Shop\n  p Item.total([1]), Bill.total([])\nend" => 1,
      "class Check\n  Item = Shop::Item\n  Rows = Shop::Bill\n  def go = [Item.total([1]), Rows.total([])]\nend\np Check.new.go" => 1 }.each do |script, edits|
      status, rows, = plan(script)
      assert_equal 0, status, "#{script} #{rows.inspect}"
      assert_equal edits, kind(rows, "edit").count { _1["path"] == "test/item_test.rb" }
      after = run_script
      File.write(File.join(@copy, "lib/item.rb"), file("lib/item.rb").sub("amount", "total"))
      File.write(File.join(@copy, "test/item_test.rb"), script)
      assert_equal run_script, after
    end
  end

  def test_a_constant_that_is_not_settled_refuses
    ["p shop.total([1])", "Item = [Shop::Item, Shop::Bill].sample\np Item.total([1])", "class Item; end\np Item.total([1])",
     "class Check\n  Item = Shop::Item\n  Item = Shop::Bill\n  p Item.total([1])\nend",
     "module Other\n  Shop = 1\nend\nclass Check\n  p Shop::Item.total([1])\nend"].each do |script|
      status, rows, = plan(script)
      assert_equal 1, status, script
      assert_equal ["a call of total in a file the type checker did not read"], kind(rows, "blocker").map { _1["reason"] }.uniq, script
    end
  end

  def test_a_helper_of_the_file_s_own_class_is_left
    script = "class Check\n  def count = 5\n  def go = count + self.count\nend\np Check.new.go"
    status, rows, = plan(script, "Shop::Item#count")
    assert_equal 0, status, rows.inspect
    assert_equal script, file("test/item_test.rb")
    assert_equal "10\n", run_script
    assert_equal 1, kind(rows, "assumption").size

    status, rows, = plan(script.sub("def go =", "def go = [1].map { count }.sum +"), "Shop::Item#count")
    assert_equal 0, status, rows.inspect
    assert_equal 2, kind(rows, "assumption").size
  end

  def test_a_stand_in_or_a_helper_of_another_class_refuses
    ["class Fake\n  def count = 5\nend", "class Check\n  def self.count = 5\n  def go = count\nend",
     "class Base\n  def count = 1\nend\nclass Check < Base\n  def go = count\nend",
     "module Early\nend\nclass Check\n  prepend Early\n  def count = 5\n  def go = count\nend",
     "class Fake < Shop::Item\n  def count = 5\n  def go = count\nend"].each do |script|
      status, = plan(script, "Shop::Item#count")
      assert_equal 1, status, script
    end
  end

  def test_a_key_is_data_and_another_literal_refuses
    ["row = { count: 1, \"count\" => 2 }\np row[:count], row.fetch(\"count\")", "p({ count: 1 })"].each do |script|
      status, rows, = plan(script, "Shop::Item#count")
      assert_equal 0, status, "#{script} #{rows.inspect}"
    end
    ["check(:count)", "double(count: 1)", "OpenStruct.new(count: 1)", "Shop::Item.new.send(:count)", "NAMES = [:count]"].each do |script|
      status, = plan(script, "Shop::Item#count")
      assert_equal 1, status, script
    end
  end
end
