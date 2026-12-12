# frozen_string_literal: true

require "test_helper"

# Changes of one method's shape that keep every call: delete, private,
# drop, and keyword.
class ShapeTest < Minitest::Test
  include FixtureProject

  def test_deletes_a_method_that_nothing_calls_with_its_comment_and_signature
    status, lines, = tydy("delete", "Tally#spare", "--write")

    assert_equal 0, status, lines.inspect
    assert_equal "written", kind(lines, "result").first["verdict"]
    refute_includes file("lib/shop.rb"), "spare"
    refute_includes file("lib/shop.rb"), "Nothing calls this."
    assert_includes file("lib/shop.rb"), "    \"\#{amount} \#{unit}\"\n  end\nend\n"
    refute_includes file("sig/shop.rbs"), "spare"
  end

  def test_refuses_to_delete_a_method_that_a_call_reaches
    status, lines, = tydy("delete", "Tally#weigh")

    assert_equal 1, status
    assert_equal ["a call reaches ::Tally#weigh"], kind(lines, "blocker").map { _1["reason"] }
  end

  def test_makes_a_method_private_when_every_call_is_on_self
    status, lines, = tydy("private", "Tally#lines_of", "--write")

    assert_equal 0, status, lines.inspect
    assert_includes file("lib/shop.rb"), "  private def lines_of(cart, verbose)"
    assert_includes file("sig/shop.rbs"), "  private def lines_of: (Cart cart, bool verbose) -> Integer"
  end

  def test_refuses_to_make_private_a_method_called_on_another_object
    status, lines, = tydy("private", "Cart#lines")

    assert_equal 1, status
    assert_includes kind(lines, "blocker").map { _1["reason"] }, "the call has the receiver cart, which a private method refuses"
  end

  def test_drops_a_parameter_the_body_never_reads
    status, lines, = tydy("drop", "Tally#lines_of", "verbose", "--write")

    assert_equal 0, status, lines.inspect
    assert_includes file("lib/shop.rb"), "def lines_of(cart)"
    assert_includes file("lib/shop.rb"), "\#{lines_of(@cart)} lines"
    assert_includes file("sig/shop.rbs"), "  def lines_of: (::Cart cart) -> ::Integer"
  end

  def test_refuses_to_drop_a_parameter_the_body_reads
    status, lines, = tydy("drop", "Tally#weigh", "unit")

    assert_equal 1, status
    assert_equal ["the body reads unit, or passes it on with super or binding"], kind(lines, "blocker").map { _1["reason"] }
  end

  def test_turns_the_last_positional_parameter_into_a_keyword
    status, lines, = tydy("keyword", "Tally#weigh", "unit", "--write")

    assert_equal 0, status, lines.inspect
    assert_includes file("lib/shop.rb"), "def weigh(amount, unit:)"
    assert_includes file("lib/shop.rb"), "weigh(@cart.sum, unit: \"kg\")"
    assert_includes file("sig/shop.rbs"), "  def weigh: (::Integer amount, unit: ::String) -> ::String"
  end

  def test_refuses_a_keyword_for_a_parameter_before_another
    status, lines, = tydy("keyword", "Tally#weigh", "amount")

    assert_equal 1, status
    assert_equal ["amount is not the last positional parameter"], kind(lines, "blocker").map { _1["reason"] }
  end
end
