# frozen_string_literal: true

require "test_helper"

# A class definition binds its name in the enclosing namespace, even when
# a read of that name would find the top-level class.
class ConstantOwnerTest < Minitest::Test
  include FixtureProject

  def setup
    @copy = Dir.mktmpdir("tydy")
    %w[lib sig].each { FileUtils.mkdir_p(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
    File.write(File.join(@copy, "lib/shop.rb"), <<~CODE)
      module Sample
        class Cart
          def count
            5
          end
        end
      end

      class Cart
      end

      class Shop
        FEE = 3
      end
    CODE
    File.write(File.join(@copy, "sig/shop.rbs"), <<~RBS)
      class Cart
      end
      class Shop
        FEE: Integer
      end
    RBS
  end

  def test_refuses_a_nested_class_when_its_namespace_is_undeclared
    assert_refused
  end

  def test_refuses_a_missing_nested_class_even_if_the_namespace_is_declared
    File.open(File.join(@copy, "sig/shop.rbs"), "a") { _1.puts "module Sample\nend" }
    assert_refused
  end

  def test_an_explicit_root_can_still_reopen_the_top_level_class
    File.write(File.join(@copy, "lib/shop.rb"), file("lib/shop.rb").sub("class Cart", "class ::Cart"))

    status, lines, = tydy("extract-constant", "lib/shop.rb:4", "5", "EXTRA")

    assert_equal 0, status, lines.inspect
    assert_equal "::Cart::EXTRA", kind(lines, "result").first["constant"]
  end

  def test_a_move_skips_the_unrelated_nested_class
    status, lines, = tydy("move-constant", "Shop::FEE", "Cart", "--write")

    assert_equal 0, status, lines.inspect
    assert_includes file("lib/shop.rb"), "\nclass Cart\n  FEE = 3\n"
    assert_includes file("sig/shop.rbs"), "class Cart\n  FEE: ::Integer\n"
  end

  private

  def assert_refused
    ruby = file("lib/shop.rb")
    rbs = file("sig/shop.rbs")
    [[], ["--write"]].each do |flags|
      status, lines, = tydy("extract-constant", "lib/shop.rb:4", "5", "EXTRA", *flags)

      assert_equal 1, status, lines.inspect
      assert_empty kind(lines, "edit")
      assert_equal ["the RBS does not know the class the literal is in"], kind(lines, "blocker").map { _1["reason"] }
      assert_equal ruby, file("lib/shop.rb")
      assert_equal rbs, file("sig/shop.rbs")
    end
  end
end
