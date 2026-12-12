# frozen_string_literal: true

require_relative "test_helper"

class NullableExtractTest < Minitest::Test
  include FixtureProject

  PATH = "lib/pricing.rb"
  SIG = "sig/pricing.rbs"

  def test_nil_and_zero_both_leave_the_caller
    status, lines, = tydy("extract", "#{PATH}:47-48", "special_price", "--write")
    assert_equal 0, status, lines.inspect
    assert_equal "checked", lines.last.dig("result", "proof")
    assert_includes file(SIG), "private def special_price: (::Integer amount) -> [bool, Integer?]"
    assert_includes file(PATH), "return [true, nil] if amount < 0"
    assert_includes file(PATH), "return [true, 0] if amount == 0"
    assert_equal [nil, 0, 4], prices
  end

  def test_bare_return_and_false
    text = original(PATH).sub("return nil if", "return if").sub("return 0 if", "return false if").sub("    amount + 1", "    true")
    prepare(text, original(SIG).sub("price: (Integer) -> Integer?", "price: (Integer) -> bool?"))
    status, lines, = tydy("extract", "#{PATH}:47-48", "guard", "--write")
    assert_equal 0, status, lines.inspect
    assert_equal [nil, false, true], prices
  end

  def test_refuses_to_capture_a_local
    text = original(PATH).sub("    amount + 1", "    guard_value_returned = amount + 1")
    prepare(text, original(SIG))
    status, lines, = tydy("extract", "#{PATH}:47", "guard", "--write")
    assert_equal 1, status, lines.inspect
    assert_includes kind(lines, "blocker").first["reason"], "guard_value_returned"
    assert_equal text, file(PATH)
  end

  def test_loss_of_narrowing_restores_both_files
    text = original(PATH).sub("return nil if amount < 0", "return nil unless amount")
    sig = original(SIG).sub("price: (Integer)", "price: (Integer?)")
    prepare(text, sig)
    status, lines, = tydy("extract", "#{PATH}:47", "guard", "--write")
    assert_equal 3, status, lines.inspect
    assert_equal text, file(PATH)
    assert_equal sig, file(SIG)
  end

  private

  def prices
    scope = Module.new
    scope.module_eval(file(PATH))
    discount = scope.const_get(:Discount).new
    [-1, 0, 3].map { discount.price(_1) }
  end

  def prepare(text, sig)
    tydy()
    File.write(File.join(@copy, PATH), text)
    File.write(File.join(@copy, SIG), sig)
  end
end
