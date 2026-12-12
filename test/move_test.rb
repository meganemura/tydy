# frozen_string_literal: true

require "test_helper"

class MoveTest < Minitest::Test
  include FixtureProject

  def test_moves_the_method_to_the_class_of_a_parameter_which_becomes_self
    status, lines, = tydy("move", "Shelf#width", "cart", "--write")
    result = kind(lines, "result").first

    assert_equal 0, status, lines.inspect
    assert_equal "written", result["verdict"]
    assert_equal "checked", result["proof"]
    assert_equal "::Cart#width", result["to"]
    assert_equal 1, result["calls"]
    assert_includes file("lib/shop.rb"), <<~RUBY
        def box_total
          Box.new.total
        end

        # How wide the cart's lines stand on a shelf.
        #: (Integer) -> Integer
        def width(gap)
          counts.sum + lines.size * gap
        end
      end
    RUBY
    assert_includes file("lib/shop.rb"), "\"\#{@cart.width(2)} wide\""
    refute_includes file("lib/shop.rb"), "def width(cart, gap)"
    assert_includes file("sig/shop.rbs"), "  def box_total: () -> Integer\n  def width: (::Integer gap) -> ::Integer\nend"
    refute_includes file("sig/shop.rbs"), "def width: (Cart cart"
  end

  def test_refuses_a_body_that_reads_the_class_it_leaves
    status, lines, = tydy("move", "Shelf#caption", "cart")

    assert_equal 1, status
    assert_equal ["the body reads the Shelf it leaves (@cart)"], kind(lines, "blocker").map { _1["reason"] }
  end

  def test_refuses_a_parameter_whose_type_is_not_a_class_of_the_project
    status, lines, = tydy("move", "Desk#price", "text")

    assert_equal 1, status
    assert_equal ["the signature does not give text one class type"], kind(lines, "blocker").map { _1["reason"] }
  end

  def test_reports_each_unsafe_read_and_write_without_editing_either_file
    path = "lib/shop.rb"
    text = original(path).sub("    cart.counts.sum + cart.lines.size * gap", "    cart = @cart\n    cart.sum + gap")
    prepare_shop(path, text)

    status, lines, = tydy("move", "Shelf#width", "cart", "--write")

    assert_equal 1, status, lines.inspect
    assert_equal ["the body reads the Shelf it leaves (@cart)", "the body sets cart"], kind(lines, "blocker").map { _1["reason"] }.sort
    assert_equal text, file(path)
    assert_equal original("sig/shop.rbs"), file("sig/shop.rbs")
  end

  def test_refuses_a_signature_that_accepts_any_arguments
    path = "sig/shop.rbs"
    text = original(path).sub("def width: (Cart cart, Integer gap)", "def width: (?)")
    prepare_shop(path, text)

    status, lines, = tydy("move", "Shelf#width", "cart", "--write")

    assert_equal 1, status, lines.inspect
    assert_equal ["the signature does not give cart one class type"], kind(lines, "blocker").map { _1["reason"] }
    assert_equal original("lib/shop.rb"), file("lib/shop.rb")
    assert_equal text, file(path)
  end

  def test_move_keeps_blank_lines_inside_the_method
    path = "lib/shop.rb"
    prepare_shop(path, original(path).sub("    cart.counts.sum + cart.lines.size * gap", "    total = cart.counts.sum\n\n    total + cart.lines.size * gap"))

    status, lines, = tydy("move", "Shelf#width", "cart", "--write")

    assert_equal 0, status, lines.inspect
    assert_includes file(path), "  def width(gap)\n    total = counts.sum\n\n    total + lines.size * gap\n  end"
  end

  def test_a_move_cannot_add_an_untyped_call
    before = Tydy::Calls.new({})
    after = Tydy::Calls.new({ "files" => [{ "calls" => [{ "kind" => "untyped" }] }] })

    assert_equal [["untyped call", 0, 1]], Tydy::Moved.new(before, after, "::Shelf#width", "::Cart#width").differences
    assert Tydy::Moved.new(after, before, "::Shelf#width", "::Cart#width").same?
  end

  private

  def prepare_shop(path, text)
    @copy = Dir.mktmpdir("tydy")
    FileUtils.cp_r(File.join(FIXTURES, "shop", "."), @copy)
    File.write(File.join(@copy, path), text)
  end
end
