# frozen_string_literal: true

require_relative "test_helper"

class RequireKeywordTest < Minitest::Test
  include FixtureProject

  PATH = "lib/pricing.rb"
  SIG = "sig/pricing.rbs"
  ARGS = ["require-keyword", "Invoice#payable", "tax", "--write"].freeze

  def test_only_the_omitted_argument_changes
    status, lines, = tydy(*ARGS)
    assert_equal 0, status, lines.inspect
    assert_equal "checked", lines.last.dig("result", "proof")
    expected = original(PATH).sub("?tax:", "tax:").sub("tax: nil)", "tax:)").sub("payable(100)", "payable(100, tax: nil)")
    assert_equal expected, file(PATH)
    assert_equal original(SIG).sub("(Integer, ?tax: Integer?) -> Integer", "(::Integer, tax: ::Integer?) -> ::Integer"), file(SIG)
    scope = Module.new
    scope.module_eval(file(PATH))
    assert_equal [100, 220], scope.const_get(:Invoice).new.amounts
    assert_equal 30, scope.const_get(:Estimate).new.amount
  end

  def test_empty_list_and_bare_call
    text = original(PATH).sub("yen, tax: nil", "tax: nil").sub("yen +", "1 +").sub("Integer, ?tax:", "?tax:")
    text = text.sub("payable(100), payable(200, tax: 20)", "payable, payable(), payable(tax: 20)")
    prepare(text, original(SIG).sub("Integer, ?tax:", "?tax:"))
    status, lines, = tydy(*ARGS)
    assert_equal 0, status, lines.inspect
    assert_includes file(PATH), "[payable(tax: nil), payable(tax: nil), payable(tax: 20)]"
  end

  def test_other_keywords_stay_in_order
    text = original(PATH).sub("yen, tax:", "yen, fee: 0, tax:").sub("100)", "100, fee: 4)").sub("?tax:", "?fee: Integer, ?tax:")
    prepare(text, original(SIG).sub("?tax:", "?fee: Integer, ?tax:"))
    status, lines, = tydy(*ARGS)
    assert_equal 0, status, lines.inspect
    assert_includes file(PATH), "payable(100, fee: 4, tax: nil)"
    assert_includes file(PATH), "payable(200, tax: 20)"
  end

  def test_double_splat
    lines = refused(original(PATH).sub("payable(100)", "payable(100, **{ tax: 10 })"))
    assert_includes lines.first["fix"], "spell out"
  end

  def test_reading_another_argument
    refused(original(PATH).sub("tax: nil", "tax: yen"))
  end

  def test_dynamic_parameter_reflection
    refused(original(PATH).sub("    yen +", "    method(__method__).parameters\n    yen +"))
  end

  def test_parameter_reflection
    refused(original(PATH).sub("    yen +", "    method(:payable).parameters\n    yen +"))
  end

  private

  def prepare(text, sig)
    tydy()
    File.write(File.join(@copy, PATH), text)
    File.write(File.join(@copy, SIG), sig)
  end

  def refused(text)
    prepare(text, original(SIG))
    status, lines, = tydy(*ARGS)
    assert_equal 1, status, lines.inspect
    assert_equal text, file(PATH)
    assert_equal original(SIG), file(SIG)
    kind(lines, "blocker")
  end
end
