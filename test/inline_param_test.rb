# frozen_string_literal: true

require_relative "test_helper"

class InlineParamTest < Minitest::Test
  include FixtureProject

  PATH = "lib/pricing.rb"
  SIG = "sig/pricing.rbs"
  ARGS = ["inline-param", "Pricing#charge", "currency", "--write"].freeze

  def test_keeps_local_and_unrelated_method
    status, lines, = tydy(*ARGS)
    assert_equal 0, status, lines.inspect
    assert_equal "checked", lines.last.dig("result", "proof")
    assert_includes file(PATH), "def charge(amount)\n    currency = :jpy"
    assert_includes file(PATH), "[charge(1), charge(2)]"
    assert_includes file(PATH), "charge(1, :usd)"
    refute_includes file(PATH), "@rbs currency"
    assert_includes file(PATH), "#: (Integer) ->"
    assert_includes file(SIG), "def charge: (::Integer) ->"
    scope = Module.new
    scope.module_eval(file(PATH))
    assert_equal [[1, :jpy], [2, :jpy]], scope.const_get(:Pricing).new.prices
  end

  def test_removing_the_only_argument_consumes_a_trailing_comma
    tydy()
    File.write(File.join(@copy, PATH), <<~CODE)
      class Pricing
        def charge(currency)
          currency
        end

        def prices
          [charge(:jpy,), charge(:jpy)]
        end
      end
    CODE
    File.write(File.join(@copy, SIG), "class Pricing\n  def charge: (Symbol) -> Symbol\n  def prices: () -> Array[Symbol]\nend\n")
    status, lines, = tydy(*ARGS)

    assert_equal 0, status, lines.inspect
    assert_includes file(PATH), "[charge(), charge()]"
    scope = Module.new
    scope.module_eval(file(PATH))
    assert_equal [:jpy, :jpy], scope.const_get(:Pricing).new.prices
  end

  def test_conflict_reports_both_calls
    text = original(PATH).sub(", charge(2, :jpy)", ",\n     charge(2, :usd)")
    lines = refused(text)
    assert_includes lines.first["reason"], "#{PATH}:9 passes :jpy"
    assert_includes lines.first["reason"], "#{PATH}:10 passes :usd"
  end

  def test_a_string_is_not_a_fixed_value
    refused(original(PATH).gsub(":jpy", '"jpy"'), original(SIG).gsub("Symbol", "String"))
  end

  def test_a_default_can_read_the_parameter_before_the_body
    refused(original(PATH).sub("amount, currency)", "amount, currency, other = currency)"),
            original(SIG).sub("Integer, Symbol)", "Integer, Symbol, ?Symbol)"))
  end

  def test_a_more_specific_receiver_type_restores_every_file
    text = original(PATH).sub("    [amount", "    currency.to_s\n    [amount")
    sig = original(SIG).sub("(Integer, Symbol)", "(Integer, Object)").sub("Integer, Symbol]", "Integer, Object]")
    check(text, sig, 3)
  end

  private

  def refused(text, sig = original(SIG))
    kind(check(text, sig, 1), "blocker")
  end

  def check(text, sig, expected)
    tydy()
    File.write(File.join(@copy, PATH), text)
    File.write(File.join(@copy, SIG), sig)
    status, lines, = tydy(*ARGS)
    assert_equal expected, status, lines.inspect
    assert_equal text, file(PATH)
    assert_equal sig, file(SIG)
    lines
  end
end
