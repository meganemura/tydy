# frozen_string_literal: true

require "test_helper"

class ExtractTest < Minitest::Test
  include FixtureProject

  def test_a_single_line_selects_the_same_cut_as_an_explicit_one_line_range
    status, lines, = tydy("extract", "lib/shop.rb:71", "tax_amount")
    assert_equal 0, status, lines.inspect
    assert_equal "lib/shop.rb:71-71", lines.last.dig("result", "from")
    assert_equal ["taxed"], lines.last.dig("result", "returns")
    assert_equal lines, tydy("extract", "lib/shop.rb:71-71", "tax_amount")[1]
  end

  def test_moves_the_lines_into_a_private_method_typed_where_the_cut_starts
    status, lines, = tydy("extract", "lib/shop.rb:71-72", "tax_rounded", "--write")
    result = kind(lines, "result").first

    assert_equal 0, status
    assert_equal "written", result["verdict"]
    assert_equal "(::Integer subtotal, ::Integer tax) -> ::Integer", result["signature"]
    assert_includes file("lib/shop.rb"), <<~RUBY
      def receipt(tax)
          subtotal = @cart.sum
          rounded = tax_rounded(subtotal, tax)
          "\#{rounded} yen"
        end

        private def tax_rounded(subtotal, tax)
          taxed = subtotal * (100 + tax) / 100
          taxed.round(-1)
        end
    RUBY
    assert_includes file("sig/shop.rbs"), "def receipt: (Integer tax) -> String\n  private def tax_rounded: (::Integer subtotal, ::Integer tax) -> ::Integer\n"
  end

  def test_returns_the_value_of_the_last_lines_of_a_method
    status, lines, = tydy("extract", "lib/shop.rb:70-73", "build", "--write")

    assert_equal 0, status
    assert_equal "(::Integer tax) -> ::String", kind(lines, "result").first["signature"]
    assert_includes file("lib/shop.rb"), "def receipt(tax)\n    build(tax)\n  end\n\n  private def build(tax)\n"
  end

  def test_refuses_lines_with_no_statement_or_a_name_the_class_has
    assert_equal ["lines 32 to 32 hold no statement"],
      kind(tydy("extract", "lib/shop.rb:32", "items")[1], "blocker").map { _1["reason"] }
    assert_equal ["::Till#receipt already exists, or a class of its hierarchy declares receipt"],
      kind(tydy("extract", "lib/shop.rb:71", "receipt")[1], "blocker").map { _1["reason"] }
    assert_equal original("lib/shop.rb"), file("lib/shop.rb")
  end

  def test_moves_a_return_when_the_lines_run_to_the_end_of_the_method
    status, lines, = tydy("extract", "lib/shop.rb:94-96", "tail_price", "--write")

    assert_equal 0, status
    assert_equal "(::String text) -> Integer", kind(lines, "result").first["signature"]
    assert_includes file("lib/shop.rb"), "return 0 unless text\n    tail_price(text)\n  end\n\n  private def tail_price(text)\n    base = text.size\n    return base if base > 100\n"
  end

  def test_returns_early_through_a_value_that_is_not_nil
    status, lines, = tydy("extract", "lib/shop.rb:95", "cap", "--write")

    assert_equal 0, status, lines.inspect
    assert_includes file("lib/shop.rb"), "    cap_value = cap(base)\n    return cap_value unless cap_value.nil?\n    base + 5\n"
    assert_includes file("lib/shop.rb"), "  private def cap(base)\n    return base if base > 100\n    nil\n  end\n"
    assert_includes file("sig/shop.rbs"), "  private def cap: (::Integer base) -> Integer?"
  end

  def test_refuses_a_return_in_lines_that_do_not_end_the_method
    status, lines, = tydy("extract", "lib/shop.rb:93-94", "head")

    assert_equal 1, status
    assert_equal [["return leaves the method around the lines", 93]], kind(lines, "blocker").map { [_1["reason"], _1["line"]] }
  end
end
