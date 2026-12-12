# frozen_string_literal: true

# Only a plain symbol can move ahead of an effectful safe-navigation receiver.
require "test_helper"

class ExtractSymbolTest < Minitest::Test
  include FixtureProject

  def setup
    @copy = Dir.mktmpdir("tydy")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
    File.write(File.join(@copy, "sig/price_book.rbs"), <<~RBS)
      class PriceBook
        def price: () -> untyped
        def rate: () -> Hash[Symbol, Integer]?
        def key: () -> Symbol
        def offer: (Symbol, value: Integer?) -> Integer?
      end
    RBS
  end

  def extract(body, text, line = 3)
    source = <<~CODE
      class PriceBook
        def price
          #{body}
        end
        def rate
          nil
        end
        def key
          :sale
        end
        def offer(name, value:)
          value
        end
      end
    CODE
    File.write(File.join(@copy, "lib/price_book.rb"), source)
    status, rows, = tydy("extract-local", "lib/price_book.rb:#{line}", text, "component", "--write")
    [status, rows, source]
  end

  def test_nested_keyword_value_round_trip
    status, rows, source = extract("offer(key, value: rate&.fetch(:sale))", ":sale")
    assert_equal 0, status, rows.inspect
    assert_includes file("lib/price_book.rb"), "component = :sale\n    offer(key, value: rate&.fetch(component))"
    status, rows, = tydy("inline-local", "lib/price_book.rb:3", "--write")
    assert_equal 0, status, rows.inspect
    assert_equal source, file("lib/price_book.rb")
  end

  def test_other_computations_and_conditional_contexts_keep_their_guards
    [
      ["rate&.fetch(key)", "key"],
      ['rate&.fetch(:"#{key}")', ':"#{key}"'],
      ['rate&.fetch("sale")', '"sale"'],
      ["rate&.fetch(:sale, 1)", ":sale"],
      ["rate.fetch(:sale)", ":sale"],
      ["rate&.fetch(:sale) if key", ":sale"],
      ["rate&.fetch(:sale) while key", ":sale"]
    ].each do |body, text|
      status, rows, source = extract(body, text)
      assert_equal 1, status, rows.inspect
      assert_empty kind(rows, "edit")
      assert_equal source, file("lib/price_book.rb")
    end
  end

  def test_the_new_assignment_must_stay_in_the_block
    status, rows, source = extract("component = :old\n    1.times do\n      rate&.fetch(:sale)\n    end\n    component", ":sale", 5)
    assert_equal 1, status, rows.inspect
    assert_match(/capture a local/, kind(rows, "blocker").fetch(0)["reason"])
    assert_equal source, file("lib/price_book.rb")
  end
end
