# frozen_string_literal: true

# Only the receiver of a complete indexed ||= runs first and once.
require "test_helper"

class LocalIndexReceiverTest < Minitest::Test
  include FixtureProject

  def setup
    @copy = Dir.mktmpdir("tydy")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
    File.write(File.join(@copy, "sig/price_book.rbs"), <<~RBS)
      class PriceBook
        @cache: Hash[String, Integer]?
        def price: (String key, PriceBook? other) -> Integer?
        def cache: () -> Hash[String, Integer]
        def amount: () -> Integer
        def accept: (Integer value) -> Integer
      end
    RBS
  end

  def write(body)
    source = <<~CODE
      class PriceBook
        def price(key, other)
          #{body}
        end
        def cache
          @cache ||= {}
        end
        def amount
          1
        end
        def accept(value)
          value
        end
      end
    CODE
    File.write(File.join(@copy, "lib/price_book.rb"), source)
    source
  end

  def test_complete_statement_and_simple_assignment_round_trip
    ["cache[key] ||= amount", "price = cache[key] ||= amount"].each do |body|
      source = write(body)
      status, rows, = tydy("extract-local", "lib/price_book.rb:3", "cache", "saved", "--write")
      assert_equal 0, status, rows.inspect
      expected = "saved = cache\n    #{body.sub('cache', 'saved')}"
      assert_equal source.sub(body, expected), file("lib/price_book.rb")
      status, rows, = tydy("inline-local", "lib/price_book.rb:3", "--write")
      assert_equal 0, status, rows.inspect
      assert_equal source, file("lib/price_book.rb")
    end
  end

  def test_indexed_receiver_does_not_gain_permission_to_capture_an_outer_local
    source = write("saved = 1\n    1.times do\n      cache[key] ||= amount\n    end\n    saved")
    status, rows, = tydy("extract-local", "lib/price_book.rb:5", "cache", "saved", "--write")
    assert_equal 1, status, rows.inspect
    assert_empty kind(rows, "edit")
    assert_equal source, file("lib/price_book.rb")
  end

  def test_other_positions_still_refuse_effectful_moves
    [
      ["cache[key.upcase] ||= 1", "key.upcase"],
      ["cache[key] ||= amount", "amount"],
      ["other&.accept(cache[key] ||= 1)", "cache"],
      ["amount + (cache[key] ||= 1)", "cache"],
      ["cache[key] ||= 1 if other", "cache"],
      ["cache[key] ||= 1 while other", "cache"],
      ["cache.dup[key] ||= 1", "cache"]
    ].each do |body, expression|
      direct = write(body)
      status, rows, = tydy("extract-local", "lib/price_book.rb:3", expression, "saved", "--write")
      assert_equal 1, status, rows.inspect
      assert_empty kind(rows, "edit")
      assert_equal direct, file("lib/price_book.rb")
      moved = write("saved = #{expression}\n    #{body.sub(expression, 'saved')}")
      status, rows, = tydy("inline-local", "lib/price_book.rb:3", "--write")
      assert_equal 1, status, rows.inspect
      assert_empty kind(rows, "edit")
      assert_equal moved, file("lib/price_book.rb")
    end
  end
end
