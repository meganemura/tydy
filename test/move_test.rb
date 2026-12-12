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
end
