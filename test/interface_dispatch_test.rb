# frozen_string_literal: true

require "test_helper"

class InterfaceDispatchTest < Minitest::Test
  include FixtureProject

  def test_an_included_interface_cannot_rule_out_a_mixin_method
    @copy = Dir.mktmpdir("interface-dispatch")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
    source = <<~RUBY
      module Label
        def title = "tea"
      end
      class Shelf
        include Label
      end
      class Desk
        def read(items)
          items.map(&:title)
        end
      end
    RUBY
    signature = <<~RBS
      module Label
        def title: () -> String
      end
      interface _Record
        def title: () -> String
      end
      class Shelf
        include Label
        include _Record
      end
      class Desk
        def read: (Array[Shelf]) -> Array[String]
      end
    RBS
    File.write(File.join(@copy, "lib/desk.rb"), source)
    File.write(File.join(@copy, "sig/desk.rbs"), signature)
    status, rows, = tydy("rename", "Label#title", "heading", "--strict", "--write")
    assert_equal 1, status, rows.inspect
    assert_includes kind(rows, "blocker").map { _1["reason"] }, "&:title calls the method by name"
    assert_equal source, file("lib/desk.rb")
    assert_equal signature, file("sig/desk.rbs")
  end
  SHELVES = <<~RUBY
    module Label
      def title = "tea"
    end
    class Shelf
      include Label
    end
    class Box
      def title = "box"
    end
    class Row
      include Enumerable
      def initialize(*items) = @items = items
      def each(&block) = @items.each(&block)
    end
    class Pile
      include Enumerable
      def initialize(*items) = @items = items
      def each(&block) = @items.reverse.each(&block)
    end
    class Desk
      def read(items)
        items.map(&:title)
      end
    end
  RUBY

  def shelves(note, items, box: "", pile: "Shelf")
    FileUtils.rm_rf(@copy) if @copy
    @copy = Dir.mktmpdir("interface-dispatch")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
    File.write(File.join(@copy, "lib/desk.rb"), SHELVES)
    File.write(File.join(@copy, "sig/desk.rbs"), <<~RBS)
      module Label
        def title: () -> String
      end
      #{note}
      interface _Record
        def title: () -> String
      end
      class Shelf
        include Label
        include _Record
      end
      class Box
        #{box}
        def title: () -> String
      end
      class Row
        include Enumerable[Shelf]
        def initialize: (*Shelf) -> void
        def each: () { (Shelf) -> void } -> void
      end
      class Pile
        include Enumerable[#{pile}]
        def initialize: (*#{pile}) -> void
        def each: () { (#{pile}) -> void } -> void
      end
      class Desk
        def read: (#{items} items) -> Array[String]
      end
    RBS
  end

  def seen(items)
    out, status = Open3.capture2e(RbConfig.ruby, "-r./lib/desk.rb", "-e", "p Desk.new.read(#{items})", chdir: @copy)
    assert status.success?, out
    out
  end

  # The classes behind the interface say which body the symbol runs, on
  # each alternative of the receiver.
  def test_a_symbol_follows_an_interface_that_lists_its_classes
    shelf = "%a{implemented_by: ::Shelf}"
    { "Array[Shelf]" => "[Shelf.new]", "(Row | Pile)" => "Pile.new(Shelf.new)" }.each do |type, value|
      shelves(shelf, type)
      before = seen(value)
      status, rows, = tydy("rename", "Label#title", "heading", "--write")
      assert_equal 0, status, [type, rows].inspect
      assert_includes file("lib/desk.rb"), "items.map(&:heading)"
      assert_equal before, seen(value)
    end
  end

  def test_a_symbol_that_one_class_or_one_alternative_answers_with_another_body_refuses
    both = "%a{implemented_by: ::Shelf, ::Box}"
    [["%a{implemented_by: ::Shelf}", "(Row | Pile)", { pile: "Box" }],
     ["%a{implemented_by: ::Shelf}", "(Row | nil)", {}],
     ["", "(Row | Pile)", {}],
     [both, "Row", { box: "include _Record" }]].each do |note, type, more|
      shelves(note, type, **more)
      status, rows, = tydy("rename", "Label#title", "heading", "--write")
      assert_equal 1, status, [note, type, rows].inspect
      assert_equal SHELVES, file("lib/desk.rb")
    end
  end
end
