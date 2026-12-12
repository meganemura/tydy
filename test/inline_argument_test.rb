# frozen_string_literal: true

# Inlining a method must preserve the argument's identity at every read.
require "test_helper"

class InlineArgumentTest < Minitest::Test
  include FixtureProject

  def inline(body, type, frozen: false, call: 'pair("tea", "jam")')
    @copy = Dir.mktmpdir("inline")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
    source = <<~CODE
      # frozen_string_literal: #{frozen}
      class Ticket
        def pair(a, b)
          #{body}
        end
        def run
          #{call}
        end
      end
    CODE
    signature = <<~RBS
      class Ticket
        def pair: (String, String) -> #{type}
        def run: () -> #{type}
      end
    RBS
    File.write(File.join(@copy, "lib/ticket.rb"), source)
    File.write(File.join(@copy, "sig/ticket.rbs"), signature)
    status, rows, = tydy("inline", "Ticket#pair", "--write")
    if status == 1
      assert_equal source, file("lib/ticket.rb")
      assert_equal signature, file("sig/ticket.rbs")
      assert kind(rows, "blocker").first["fix"]
    end
    [status, rows]
  end

  def test_two_reads_of_the_second_parameter
    status, rows = inline("b.equal?(b)", "bool")
    assert_equal 1, status, rows.inspect
    assert_match(/argument 2 may create a different string/, kind(rows, "blocker").first["reason"])
  end

  def test_one_read_in_a_block
    status, rows = inline("Array.new(2) { a }", "Array[String]")
    assert_equal 1, status, rows.inspect
    assert_match(/argument 1 may create a different string/, kind(rows, "blocker").first["reason"])
  end

  def test_one_read_in_a_loop
    status, rows = inline("a while false", "nil")
    assert_equal 1, status, rows.inspect
    assert_match(/argument 1 may create a different string/, kind(rows, "blocker").first["reason"])
  end

  def test_shadowing_does_not_count_as_a_parameter_read
    status, rows = inline("a.chars.map { |a| a + a }", "Array[String]")
    assert_equal 0, status, rows.inspect
    assert_includes file("lib/ticket.rb"), '"tea".chars.map { |a| a + a }'
  end

  def test_two_reads_of_a_frozen_argument
    status, rows = inline("a.equal?(a)", "bool", frozen: true)
    assert_equal 0, status, rows.inspect
    assert_includes file("lib/ticket.rb"), '"tea".equal?("tea")'
  end

  def test_a_mutable_string_can_be_saved_in_a_local
    status, rows = inline("a.equal?(a)", "bool", call: "saved = \"tea\"\n    pair(saved, \"jam\")")
    assert_equal 0, status, rows.inspect
    assert_includes file("lib/ticket.rb"), "saved.equal?(saved)"
  end
end
