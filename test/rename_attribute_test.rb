# frozen_string_literal: true

# An attribute names a method and an instance variable at once, and a rename
# of the method keeps the values the variable holds.
require "test_helper"
require "open3"

class RenameAttributeTest < Minitest::Test
  include FixtureProject

  def project(ruby, rbs)
    @copy = Dir.mktmpdir("attribute")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
    File.write(File.join(@copy, "lib/item.rb"), ruby)
    File.write(File.join(@copy, "sig/item.rbs"), rbs)
  end

  def run_ruby(code)
    out, status = Open3.capture2e(RbConfig.ruby, "-r", File.join(@copy, "lib/item.rb"), "-e", code)
    assert_predicate status, :success?, out
    out
  end

  RUBY = <<~CODE
    class Item
      attr_reader :price

      def initialize(price)
        @price = price
      end

      def double = price * 2
    end
  CODE

  RBS = <<~CODE
    class Item
      attr_reader price: Integer
      def initialize: (Integer price) -> void
      def double: () -> Integer
    end
  CODE

  def test_a_reader_keeps_reading_the_variable_under_its_old_name
    project(RUBY, RBS)
    status, rows, = tydy("rename", "Item#price", "cost", "--write")

    assert_equal 0, status, rows.inspect
    assert_equal "written", kind(rows, "result").first["verdict"]
    assert_equal RUBY.sub("attr_reader :price", "def cost = @price").sub("= price *", "= cost *"), file("lib/item.rb")
    assert_equal RBS.sub("attr_reader price", "attr_reader cost (@price)"), file("sig/item.rbs")
    assert_equal "6", run_ruby("print Item.new(3).double")
  end

  def test_a_reader_among_others_leaves_the_list_and_keeps_its_comment
    ruby = <<~CODE
      # rbs_inline: enabled

      class Item
        # What it costs, 値段
        private attr_reader :name, :price, :size #: Integer

        attr_writer :price #: Integer

        # @rbs price: Integer
        def initialize(price) #: void
          @price = @name = @size = price
        end

        def sum = name + price + size #: Integer
      end
    CODE
    project(ruby, <<~CODE)
      class Item
        private attr_reader name: Integer
        private attr_reader price: Integer
        private attr_reader size: Integer
        attr_writer price: Integer
        def initialize: (Integer price) -> void
        def sum: () -> Integer
      end
    CODE
    status, rows, = tydy("rename", "Item#price", "cost", "--write")

    assert_equal 0, status, rows.inspect
    assert_includes file("lib/item.rb"), <<-CODE
class Item
  # @rbs @price: Integer

  # What it costs, 値段
  private def cost #: Integer
    @price
  end
  private attr_reader :name, :size #: Integer

  attr_writer :price #: Integer
    CODE
    assert_includes file("sig/item.rbs"), "  private attr_reader cost (@price): Integer\n"
    assert_includes file("sig/item.rbs"), "  attr_writer price: Integer\n"
    assert_equal "10", run_ruby("i = Item.new(3); i.price = 4; print i.sum")
  end

  def test_a_reader_inside_a_longer_line_is_refused
    ruby = RUBY.sub("attr_reader :price", "attr_reader :price; SIZE = 1")
    project(ruby, RBS)
    status, rows, = tydy("rename", "Item#price", "cost", "--write")

    assert_equal 1, status
    assert_equal "put the attr_reader on a line of its own", kind(rows, "blocker").fetch(0)["fix"]
    assert_equal ruby, file("lib/item.rb")
  end

  def test_the_reader_of_a_pair_does_not_stop_a_rename_of_the_writer
    project(<<~CODE, <<~SIG)
      class Item
        attr_reader :price

        def price=(value)
          @price = value
        end

        def fill
          self.price = 3
          price
        end
      end
    CODE
      class Item
        @price: Integer
        attr_reader price: Integer
        def price=: (Integer value) -> Integer
        def fill: () -> Integer
      end
    SIG
    status, rows, = tydy("rename", "Item#price=", "cost=", "--write")

    assert_equal 0, status, rows.inspect
    assert_includes file("lib/item.rb"), "attr_reader :price\n"
    assert_includes file("lib/item.rb"), "self.cost = 3\n    price\n"
    assert_equal "3", run_ruby("print Item.new.fill")
  end

  def test_an_attr_writer_is_refused_because_it_writes_the_variable
    project(RUBY.sub("attr_reader :price", "attr_reader :price\n  attr_writer :price"), RBS.sub("attr_reader price: Integer", "attr_reader price: Integer\n  attr_writer price: Integer"))
    status, rows, = tydy("rename", "Item#price=", "cost=", "--write")

    assert_equal 1, status
    blocker = kind(rows, "blocker").fetch(0)
    assert_equal 3, blocker["line"]
    assert_equal "attr_writer :price also names @price, which keeps its name", blocker["reason"]
  end
end
