# frozen_string_literal: true

require "test_helper"

class InlineTest < Minitest::Test
  include FixtureProject

  def test_puts_the_body_in_place_of_the_call_and_removes_the_method
    status, lines, = typeshift("inline", "Label#shout", "--write")

    assert_equal 0, status
    assert_equal "written", kind(lines, "result").first["verdict"]
    assert_includes file("lib/shop.rb"), "def tag(price)\n    \"\#{@name.upcase}: \#{price}\"\n  end\nend\n"
    refute_includes file("lib/shop.rb"), "def shout"
    refute_includes file("sig/shop.rbs"), "def shout"
  end

  def test_refuses_a_method_an_override_shares
    status, lines, = typeshift("inline", "Item#total")

    assert_equal 1, status
    assert_match(/are one method/, kind(lines, "blocker").first["reason"])
  end

  def test_extract_and_inline_undo_each_other
    typeshift("extract", "lib/shop.rb:71-72", "tax_rounded", "--write")
    status, = typeshift("inline", "Till#tax_rounded", "--write")

    refute_equal 0, status, "a body of two statements stays a method"
  end
end
