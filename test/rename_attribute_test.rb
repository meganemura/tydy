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

  def test_a_reader_on_its_own_line_can_still_return_names
    ruby = RUBY.sub("attr_reader :price", "NAMES =\n    attr_reader :price")
    project(ruby, RBS)
    status, rows, = tydy("rename", "Item#price", "cost", "--strict", "--write")
    assert_equal 1, status, rows.inspect
    assert_match(/attr_reader returns names/, kind(rows, "blocker").first["reason"])
    assert_equal ruby, file("lib/item.rb")
    assert_equal RBS, file("sig/item.rbs")
    assert_equal "[:price]", run_ruby("p Item::NAMES").strip
  end

  def test_a_writer_can_return_names_through_a_class_expression
    ruby = "NAMES = class Item\n  attr_writer :price\nend\n"
    project(ruby, "class Item\n  attr_writer price: Integer\nend\n")
    status, rows, = tydy("rename", "Item#price=", "cost=", "--write")
    assert_equal 1, status, rows.inspect
    assert_match(/attr_writer returns names/, kind(rows, "blocker").first["reason"])
    assert_equal ruby, file("lib/item.rb")
    assert_equal "[:price=]", run_ruby("p NAMES").strip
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

  PAIR = <<~CODE
    # rbs_inline: enabled

    class Item
      # What it costs
      attr_accessor :name, :price #: Integer

      def initialize #: void
        @name = @price = 1
      end

      def fill #: Integer
        self.price = 3
        self.price += 1
        price + name
      end
    end
  CODE

  PAIR_SIG = <<~CODE
    class Item
      attr_accessor name: Integer
      # What it costs
      attr_accessor price: Integer
      def initialize: () -> void
      def fill: () -> Integer
    end
  CODE

  def test_each_half_of_a_pair_is_renamed_in_its_own_run
    ruby = PAIR.sub("self.price += 1", "self.price = price + 1")
    project(ruby, PAIR_SIG)
    status, rows, = tydy("rename", "Item#price", "cost", "--write")
    assert_equal 0, status, rows.inspect
    assert_includes file("lib/item.rb"), "  # What it costs\n  def cost = @price #: Integer\n  attr_writer :price #: Integer\n  attr_accessor :name #: Integer\n"
    assert_includes file("lib/item.rb"), "self.price = cost + 1\n    cost + name\n"
    assert_includes file("sig/item.rbs"), "  # What it costs\n  attr_reader cost (@price): Integer\n  attr_writer price: Integer\n"
    assert_equal "5", run_ruby("print Item.new.fill")

    status, rows, = tydy("rename", "Item#price=", "cost=", "--write")
    assert_equal 0, status, rows.inspect
    assert_includes file("lib/item.rb"), "  #: (Integer value) -> Integer\n  def cost=(value)\n    @price = value\n  end\n"
    refute_match(/attr_\w+ .*:price/, file("lib/item.rb"))
    assert_includes file("lib/item.rb"), "self.cost = cost + 1\n"
    assert_includes file("sig/item.rbs"), "  attr_writer cost (@price): Integer\n"
    assert_equal "5", run_ruby("print Item.new.fill")
  end

  def test_a_line_that_reads_and_writes_both_halves_refuses
    project(PAIR, PAIR_SIG)
    ["price", "price="].each do |name|
      status, rows, = tydy("rename", "Item##{name}", name.sub("price", "cost"), "--write")
      assert_equal 1, status, rows.inspect
      assert_equal ["self.price += 1 calls price and price= by one name"], kind(rows, "blocker").map { _1["reason"] }
      assert_equal PAIR, file("lib/item.rb")
    end
  end

  def test_the_type_of_a_writer_that_is_a_union_is_grouped
    project("# rbs_inline: enabled\n\nclass Item\n  attr_writer :price #: Integer | String\nend\n", "class Item\n  attr_writer price: Integer | String\nend\n")
    status, rows, = tydy("rename", "Item#price=", "cost=", "--write")
    assert_equal 0, status, rows.inspect
    assert_includes file("lib/item.rb"), "  # @rbs @price: Integer | String\n\n  #: ((Integer | String) value) -> (Integer | String)\n  def cost=(value)\n"
  end

  def test_a_private_writer_with_a_plain_comment
    project(<<~CODE, <<~SIG)
      class Item
        private attr_writer :price # in cents

        def fill
          self.price = 3
          @price
        end
      end
    CODE
      class Item
        private attr_writer price: Integer
        def fill: () -> Integer
      end
    SIG
    status, rows, = tydy("rename", "Item#price=", "cost=", "--write")
    assert_equal 0, status, rows.inspect
    assert_includes file("lib/item.rb"), "  # in cents\n  private def cost=(value)\n    @price = value\n  end\n"
    assert_includes file("sig/item.rbs"), "  private attr_writer cost (@price): Integer\n"
    assert_equal "3", run_ruby("print Item.new.fill")
    assert_match(/private method/, Open3.capture2e(RbConfig.ruby, "-r", File.join(@copy, "lib/item.rb"), "-e", "Item.new.cost = 1").first)
  end
end
