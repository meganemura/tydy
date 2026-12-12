# frozen_string_literal: true

require "test_helper"

class ExtractTest < Minitest::Test
  include FixtureProject

  def test_moves_the_lines_into_a_private_method_typed_where_the_cut_starts
    status, lines, = typeshift("extract", "lib/shop.rb:71-72", "tax_rounded", "--write")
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
          rounded = taxed.round(-1)
        end
    RUBY
    assert_includes file("sig/shop.rbs"), "def receipt: (Integer tax) -> String\n  private def tax_rounded: (::Integer subtotal, ::Integer tax) -> ::Integer\n"
  end

  def test_returns_the_value_of_the_last_lines_of_a_method
    status, lines, = typeshift("extract", "lib/shop.rb:70-73", "build", "--write")

    assert_equal 0, status
    assert_equal "(::Integer tax) -> ::String", kind(lines, "result").first["signature"]
    assert_includes file("lib/shop.rb"), "def receipt(tax)\n    build(tax)\n  end\n\n  private def build(tax)\n"
  end

  def test_refuses_lines_with_no_statement_or_a_name_the_class_has
    assert_equal ["lines 32 to 32 hold no statement"],
      kind(typeshift("extract", "lib/shop.rb:32", "items")[1], "blocker").map { _1["reason"] }
    assert_equal ["::Till#receipt already exists, or a class of its hierarchy declares receipt"],
      kind(typeshift("extract", "lib/shop.rb:71", "receipt")[1], "blocker").map { _1["reason"] }
    assert_equal original("lib/shop.rb"), file("lib/shop.rb")
  end
end
