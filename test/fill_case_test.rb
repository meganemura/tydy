# frozen_string_literal: true

require_relative "test_helper"

class FillCaseTest < Minitest::Test
  include FixtureProject

  def test_an_alias_and_multiple_literals_in_one_when
    status, lines, = tydy("fill-case", "lib/status.rb:4")
    assert_equal 0, status
    assert_equal [":open"], lines.last.dig("result", "missing")
    assert_equal false, lines.last.dig("result", "complete")
    assert_equal original("lib/status.rb"), file("lib/status.rb")
  end

  def test_the_guard_already_handled_open
    _, lines, = tydy("fill-case", "lib/status.rb:12")
    assert_equal [":void"], lines.last.dig("result", "missing")
  end

  def test_a_duplicate_does_not_hide_another_value
    replace_in("lib/status.rb", ":paid, :void", ":paid, :paid")
    _, lines, = tydy("fill-case", "lib/status.rb:4")
    assert_equal [":open", ":void"], lines.last.dig("result", "missing")
  end

  def test_every_symbol_is_listed
    replace_in("lib/status.rb", ":paid, :void", ":paid, :void, :open")
    _, lines, = tydy("fill-case", "lib/status.rb:4")
    assert_equal [], lines.last.dig("result", "missing")
    assert_equal true, lines.last.dig("result", "complete")
  end

  def test_a_broad_symbol_has_no_finite_set
    replace_in("sig/status.rbs", "(state)", "(Symbol)")
    status, lines, = tydy("fill-case", "lib/status.rb:4")
    assert_equal 1, status
    assert_includes kind(lines, "blocker").first.fetch("fix"), "literal union"
  end

  def test_a_dynamic_when_is_not_a_list
    replace_in("lib/status.rb", ":paid, :void", "status")
    status, lines, = tydy("fill-case", "lib/status.rb:4")
    assert_equal 1, status
    assert_includes kind(lines, "blocker").first.fetch("reason"), "literal"
  end

  def test_no_implicit_writes
    status, _, error = tydy("fill-case", "lib/status.rb:4", "--write")
    assert_equal 2, status
    assert_includes error, "omit --write"
    assert_equal original("lib/status.rb"), file("lib/status.rb")
  end

  private

  def replace_in(path, from, to)
    tydy()
    File.write(File.join(@copy, path), file(path).sub(from, to))
  end
end
