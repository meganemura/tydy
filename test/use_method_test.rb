# frozen_string_literal: true

require_relative "test_helper"

class UseMethodTest < Minitest::Test
  include FixtureProject

  PATH = "lib/quote.rb"
  HELPER = "Quote#line_total"

  def test_the_call_has_the_result_of_the_expression
    status, lines, = tydy("use-method", HELPER, "#{PATH}:5", "--write")
    assert_equal 0, status, lines.inspect
    assert_equal "checked", lines.last.dig("result", "proof")
    assert_equal original(PATH).sub("row.price * row.qty", "line_total(row)"), file(PATH)
    assert_equal original("sig/quote.rbs"), file("sig/quote.rbs")
  end

  def test_the_same_expression_can_reach_different_readers
    status, lines, = tydy("use-method", HELPER, "#{PATH}:9", "--write")
    assert_equal 1, status
    reason = kind(lines, "blocker").first.fetch("reason")
    assert_includes reason, "QuoteRow#price"
    assert_includes reason, "EstimateRow#price"
    assert_equal original(PATH), file(PATH)
  end

  def test_reading_the_next_row_twice_cannot_become_one_call
    status, lines, = tydy("use-method", HELPER, "#{PATH}:13", "--write")
    assert_equal 1, status
    assert_includes kind(lines, "blocker").first.fetch("fix"), "same local"
    assert_equal original(PATH), file(PATH)
  end

  def test_a_wider_return_type_puts_the_line_back
    tydy()
    sig = File.join(@copy, "sig/quote.rbs")
    File.write(sig, File.read(sig).gsub("(QuoteRow) -> Integer", "(QuoteRow) -> Numeric"))
    status, lines, = tydy("use-method", HELPER, "#{PATH}:5", "--write")
    assert_equal 3, status, lines.inspect
    assert_equal original(PATH), file(PATH)
  end
end
