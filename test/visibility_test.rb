# frozen_string_literal: true

# A class body names the method it makes private, which goes with a rename.
require "test_helper"

class VisibilityTest < Minitest::Test
  include FixtureProject

  def plan(first, second, *args, definition: "def total = 2")
    FileUtils.rm_rf(@copy) if @copy
    @copy = Dir.mktmpdir("visibility")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
    File.write(File.join(@copy, "lib/item.rb"), <<~CODE)
      class Item
        def self.total = 1
        def self.sum = total
        #{definition}
        def raw = total
        #{first}
      end

      class Bill
        def self.total = 5
        def self.sum = total
        def total = 6
        def raw = total
        #{second}
      end
    CODE
    File.write(File.join(@copy, "sig/item.rbs"), %w[Item Bill].map { |name| <<~CODE }.join)
      class #{name}
        def self.total: () -> Integer
        def self.sum: () -> Integer
        def total: () -> Integer
        def raw: () -> Integer
      end
    CODE
    tydy(*args)
  end

  def run_project
    out, status = Open3.capture2e(RbConfig.ruby, "-r./lib/item.rb", "-e", "p [Item, Bill].map { |c| [c.sum, c.new.raw, c.private_methods(false).size, c.private_instance_methods(false).size, c.protected_instance_methods.size] }", chdir: @copy)
    assert status.success?, out
    out
  end

  def test_the_name_is_renamed_with_the_method_and_left_elsewhere
    [["Item.total", "private_class_method :total, :sum"], ["Item.total", "private_class_method %i[total sum]"],
     ["Item.total", "class << self; private :total; end"], ["Item#total", "private :total"], ["Item#total", "private %i[total raw]"],
     ["Item#total", "protected \"total\""], ["Item#total", "private_class_method :total"], ["Item.total", "private :total"]].each do |target, line|
      line = line.sub(", :sum", "").sub(" sum]", "]").sub(" raw]", "]")
      plan(line, line, "refs", target)
      before = run_project
      status, rows, = tydy("rename", target, "amount", "--write")
      assert_equal 0, status, "#{target} #{line} #{rows.inspect}"
      assert_equal before, run_project, line
      assert_equal 1, file("lib/item.rb").scan(line).size + (rows.any? { _1.dig("edit", "kind") == "visibility" } ? 0 : -1), line
    end
  end

  def test_visibility_results_can_expose_the_old_name
    ["VALUE = public :total", "keep(protected 'total')", "VALUE = private %i[total raw]",
     "VALUE = class << self; public :total; end"].each do |line|
      target = line.include?("class <<") ? "Item.total" : "Item#total"
      status, rows, = plan(line, "", "rename", target, "amount", "--strict", "--write")
      assert_equal 1, status, rows.inspect
      assert kind(rows, "blocker").any? { _1["reason"].match?(/(private|protected|public)\(:total\)/) }, rows.inspect
      assert_includes file("lib/item.rb"), line
      refute_includes file("sig/item.rbs"), "amount"
    end
  end

  def test_a_definition_also_returns_its_name
    ["VALUE = def total = 3", "VALUE = private def total = 3",
     "VALUE = class ::Item; def total = 3; end"].each do |line|
      status, rows, = plan(line, "", "rename", "Item#total", "amount", "--strict", "--write", definition: "")
      assert_equal 1, status, rows.inspect
      assert kind(rows, "blocker").any? { _1["reason"].include?("returns its name") }, rows.inspect
      assert_includes file("lib/item.rb"), line
    end
  end

  def test_a_nested_class_returns_only_its_last_statement
    plan(":done", "", "refs", "Item#total", definition: "def total = 3")
    File.write(File.join(@copy, "lib/item.rb"), file("lib/item.rb").sub("class Item", "VALUE = class Item"))
    status, rows, = tydy("rename", "Item#total", "amount", "--strict", "--write")
    assert_equal 0, status, rows.inspect
    assert_includes file("lib/item.rb"), "def amount = 3"
    out, result = Open3.capture2e(RbConfig.ruby, "-r./lib/item.rb", "-e",
      "p [VALUE, Item.new.raw]", chdir: @copy)
    assert result.success?, out
    assert_equal "[:done, 3]", out.strip
  end

  def test_a_nested_class_can_save_a_nonfinal_definition
    line = "class ::Item; SAVED = def total = 3; :done; end"
    status, rows, = plan(line, "", "rename", "Item#total", "amount", "--write", definition: "")
    assert_equal 1, status, rows.inspect
    assert kind(rows, "blocker").any? { _1["reason"].include?("returns its name") }, rows.inspect
    assert_includes file("lib/item.rb"), line
  end

  def test_a_standalone_private_definition_still_renames
    status, rows, = plan("private def total = 3", "", "rename", "Item#total", "amount", "--strict", "--write", definition: "")
    assert_equal 0, status, rows.inspect
    assert_includes file("lib/item.rb"), "private def amount = 3"
    assert_equal "[[1, 3], [5, 6]]", Open3.capture2(RbConfig.ruby, "-r./lib/item.rb", "-e",
      "print [Item, Bill].map { |c| [c.sum, c.new.raw] }", chdir: @copy).first
  end

  def test_a_name_in_a_block_refuses
    status, rows, = plan("[1].each { private :total }", "", "rename", "Item#total", "amount")
    assert_equal 1, status
    assert_match(/private\(:total\)/, kind(rows, "blocker").first["reason"])
  end
end
