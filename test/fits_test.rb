# frozen_string_literal: true

require_relative "test_helper"

class FitsTest < Minitest::Test
  include FixtureProject

  SOURCE = "lib/invoice.rb"
  SIG = "sig/invoice.rbs"

  def fits(*flags, at: "#{SOURCE}:9:5")
    tydy("fits", at, "--keyword", "amount", *flags, fixture: "fits")
  end

  def change(path, from, to)
    tydy(fixture: "fits")
    File.write(File.join(@copy, path), file(path).sub(from, to))
  end

  def test_lists_all_fits_after_a_guard_without_writing
    status, lines, = fits
    assert_equal 0, status
    assert_equal %w[fee tax total], kind(lines, "candidate").map { _1.fetch("name") }
    assert_equal [7, 6, 6], kind(lines, "candidate").map { _1.fetch("line") }
    assert_equal %w[memo other], kind(lines, "excluded").map { _1.fetch("name") }
    assert_equal "::Integer", lines.last.dig("result", "expected")
    assert_equal "::Invoice#pay", lines.last.dig("result", "method")
    [SOURCE, SIG].each { assert_equal original(_1, fixture: "fits"), file(_1) }
  end

  def test_unguarded_nullable_and_existing_value_are_not_suggested
    change(SOURCE, "return 0 unless tax", "pay(amount: total)")
    _, lines, = fits(at: "#{SOURCE}:8:5")
    assert_equal ["fee"], kind(lines, "candidate").map { _1.fetch("name") }
    assert_includes kind(lines, "excluded").map { _1.fetch("name") }, "tax"
  end

  def test_no_fits_is_a_successful_query
    change(SIG, "(Integer, Integer?, String, untyped)", "(String, String?, String, untyped)")
    change(SOURCE, "fee = 5", 'fee = "no"')
    status, lines, = fits
    assert_equal 0, status
    assert_equal 0, lines.last.dig("result", "candidates")
  end

  def test_a_later_assignment_is_not_a_candidate_at_an_earlier_call
    change(SOURCE, "pay(amount: 0)", "pay(amount: 0)\n    later = 2\n    later")
    status, lines, = fits
    assert_equal 0, status, lines.inspect
    assert_includes kind(lines, "candidate").map { _1["name"] }, "fee"
    refute_includes kind(lines, "candidate").map { _1["name"] }, "later"
  end

  def test_no_suggestion_for_a_conditional_binding
    change(SOURCE, "fee = 5", "fee = 5 if tax")
    _, lines, = fits
    refute_includes kind(lines, "candidate").map { _1.fetch("name") }, "fee"
  end

  def test_a_method_rescue_keeps_prior_locals_only_in_the_protected_body
    change(SOURCE, "pay(amount: 0)", "pay(amount: 0)\n  rescue ArgumentError\n    pay(amount: 0)")
    status, lines, = fits
    assert_equal 0, status
    assert_includes kind(lines, "candidate").map { _1.fetch("name") }, "fee"

    status, lines, = fits(at: "#{SOURCE}:11:5")
    assert_equal 0, status
    refute_includes kind(lines, "candidate").map { _1.fetch("name") }, "fee"
  end

  def test_rejects_a_shadowed_block_argument
    change(SOURCE, "pay(amount: 0)", "[1].each { |tax| pay(amount: 0) }")
    status, lines, = fits(at: "#{SOURCE}:9:22")
    assert_equal 1, status
    assert_includes kind(lines, "blocker").first.fetch("reason"), "outside blocks"
  end

  def test_rejects_an_overload
    change(SIG, "(amount: Integer) -> Integer", "(amount: Integer) -> Integer\n         | (amount: String) -> String")
    status, lines, = fits
    assert_equal 1, status
    assert_includes kind(lines, "blocker").first.fetch("fix"), "overloads"
  end

  def test_rejects_a_missing_or_forwarded_argument
    change(SOURCE, "pay(amount: 0)", "pay(**{amount: 0})")
    assert_equal 1, fits.first
    change(SOURCE, "pay(**{amount: 0})", "pay()")
    assert_equal 1, fits.first
  end

  def test_requires_a_live_read_only_query
    assert_equal 2, fits("--write").first
    assert_equal 2, fits("--calls", "calls.json").first
    assert_equal 2, fits(at: "#{SOURCE}:9").first
    assert_equal 2, tydy("fits", "#{SOURCE}:9:5", fixture: "fits").first
  end
end
