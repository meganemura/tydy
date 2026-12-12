# frozen_string_literal: true

require "test_helper"

# The surrounding scope and statement of a nested expression.
class ExpressionSearchTest < Minitest::Test
  include FixtureProject

  def setup
    @copy = Dir.mktmpdir("tydy")
    %w[lib sig].each { FileUtils.mkdir_p(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
    File.write(File.join(@copy, "lib/shop.rb"), <<~CODE)
      class Sample
        def count
          5
        end
      end

      module Shop
        FEE = 4
        class Cart
          def total(price)
            amount = ((price + 2)) * 3
            amount
          end
        end
      end
    CODE
    File.write(File.join(@copy, "sig/shop.rbs"), <<~RBS)
      module Shop
        FEE: Integer
        class Cart
          def total: (Integer price) -> Integer
        end
      end
    RBS
  end

  def test_extracts_a_literal_to_its_innermost_class
    status, lines, = tydy("extract-constant", "lib/shop.rb:11", "2", "EXTRA", "--write")

    assert_equal 0, status, lines.inspect
    assert_includes file("lib/shop.rb"), "  class Cart\n    EXTRA = 2\n"
    assert_includes file("sig/shop.rbs"), "  class Cart\n    EXTRA: ::Integer\n"
  end

  def test_refuses_a_literal_in_a_class_without_a_signature
    before = file("lib/shop.rb")
    status, lines, = tydy("extract-constant", "lib/shop.rb:3", "5", "EXTRA", "--write")

    assert_equal 1, status, lines.inspect
    assert_equal ["the RBS does not know the class the literal is in"], kind(lines, "blocker").map { _1["reason"] }
    assert_equal before, file("lib/shop.rb")
  end

  def test_places_the_new_local_before_the_statement_outside_both_parentheses
    status, lines, = tydy("extract-local", "lib/shop.rb:11", "price + 2", "base", "--write")

    assert_equal 0, status, lines.inspect
    assert_includes file("lib/shop.rb"), "      base = price + 2\n      amount = ((base)) * 3"
  end

  def test_finds_a_nested_destination_after_an_undeclared_class
    status, lines, = tydy("move-constant", "Shop::FEE", "Shop::Cart", "--write")

    assert_equal 0, status, lines.inspect
    assert_includes file("lib/shop.rb"), "  class Cart\n    FEE = 4\n"
    assert_includes file("sig/shop.rbs"), "  class Cart\n    FEE: ::Integer\n"
  end
end
