# frozen_string_literal: true

# A new assignment inside a block can capture an outer name never read by the block.
require "test_helper"

class ExtractLocalCaptureTest < Minitest::Test
  include FixtureProject

  def setup
    @copy = Dir.mktmpdir("tydy")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
    File.write(File.join(@copy, "sig/price_book.rbs"), <<~RBS)
      class PriceBook
        def price: (Array[Hash[Symbol, Symbol]?] rows) -> Symbol
      end
    RBS
  end

  def extract(body, name = "chosen")
    # Non-ASCII text before the edit catches character/byte offset confusion.
    source = <<~CODE
      # Café
      class PriceBook
        def price(rows)
          #{body}
        end
      end
    CODE
    File.write(File.join(@copy, "lib/price_book.rb"), source)
    line = source.lines.index { _1.include?(":after") } + 1
    status, rows, = tydy("extract-local", "lib/price_book.rb:#{line}", ":after", name, "--write")
    [status, rows, source]
  end

  def test_refuse_writing_through_a_block_or_lambda
    [
      "rows.each do |entry|\n      entry&.fetch(:after)\n    end",
      "callback = ->(entry) do\n      entry&.fetch(:after)\n    end\n    callback.call(rows.first)",
      "1.times do\n      rows.each do |entry|\n        entry&.fetch(:after)\n      end\n    end"
    ].each do |inside|
      status, rows, original = extract("chosen = :before\n    #{inside}\n    chosen")
      assert_equal 1, status, rows.inspect
      assert_equal original, file("lib/price_book.rb")
      assert_empty kind(rows, "edit")
      blocker = kind(rows, "blocker").fetch(0)
      assert_match(/capture a local/, blocker["reason"])
      assert blocker["fix"]
    end
  end

  def test_nearest_binding_can_itself_be_a_block_local
    status, rows, original = extract(<<~CODE.chomp)
      result = :initial
          1.times do |; chosen|
            chosen = :before
            rows.each do |entry|
              entry&.fetch(:after)
            end
            result = chosen
          end
          result
    CODE
    assert_equal 1, status, rows.inspect
    assert_match(/capture a local/, kind(rows, "blocker").fetch(0)["reason"])
    assert_equal original, file("lib/price_book.rb")
  end

  def test_a_later_declaration_does_not_capture_the_block_assignment
    status, rows, = extract("rows.each do |entry|\n      entry&.fetch(:after)\n    end\n    chosen = :later\n    chosen")
    assert_equal 0, status, rows.inspect
    assert_includes file("lib/price_book.rb"), "chosen = :after\n      entry&.fetch(chosen)"
  end

  def test_a_fresh_lambda_local_still_works
    status, rows, = extract("callback = ->(entry) do\n      entry&.fetch(:after)\n    end\n    callback.call(rows.first)\n    :done", "saved")
    assert_equal 0, status, rows.inspect
    assert_includes file("lib/price_book.rb"), "saved = :after\n      entry&.fetch(saved)"
  end
end
