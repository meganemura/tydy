# frozen_string_literal: true

# Inlining a method must preserve the argument's identity at every read.
require "test_helper"

class InlineArgumentTest < Minitest::Test
  include FixtureProject

  def inline(body, type, frozen: false, call: 'pair("tea", "jam")', second: "String", output: type)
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
        def pair: (String, #{second}) -> #{type}
        def run: () -> #{output}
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

  def test_a_block_parameter_cannot_capture_the_substituted_local
    status, rows = inline('["jam"].map { |name| a }.first || ""', "String", call: "name = \"tea\"\n    pair(name, \"jam\")")
    assert_equal 1, status, rows.inspect
    assert_match(/capture name/, kind(rows, "blocker").first["reason"])
  end

  def test_a_distinct_block_parameter_preserves_the_binding
    status, rows = inline('["jam"].map { |item| a }.first || ""', "String", call: "name = \"tea\"\n    pair(name, \"jam\")")
    assert_equal 0, status, rows.inspect
    assert_includes file("lib/ticket.rb"), 'map { |item| name }'
  end

  def test_body_may_call_a_writer_before_reading_the_parameter
    call = "name = \"tea\"\n    change = -> { name = \"jam\"; \"\" }\n    pair(name, change)"
    status, rows = inline("b.call + a", "String", call: call, second: "^() -> String")
    assert_equal 1, status, rows.inspect
    assert_match(/delay the read of name/, kind(rows, "blocker").first["reason"])
  end

  def test_a_leading_receiver_is_still_read_before_the_writer
    call = "name = \"tea\"\n    change = -> { name = \"jam\"; \"\" }\n    pair(name, change)"
    status, rows = inline("a.upcase + b.call", "String", call: call, second: "^() -> String")
    assert_equal 0, status, rows.inspect
    assert_includes file("lib/ticket.rb"), "name.upcase + change.call"
  end

  def test_a_returned_lambda_may_read_after_the_next_assignment
    call = "name = \"tea\"\n    read = pair(name, \"jam\")\n    name = \"jam\"\n    read.call"
    status, rows = inline("-> { a }", "^() -> String", output: "String", call: call)
    assert_equal 1, status, rows.inspect
    assert_match(/delay the read of name/, kind(rows, "blocker").first["reason"])
  end

  def test_block_writing_a_parameter_cannot_write_the_callers_local
    call = "a = \"tea\"\n    pair(\"coffee\", \"jam\")\n    a"
    status, rows = inline('["jam"].map { |x| a = x }.first || ""', "String", call: call)
    assert_equal 1, status, rows.inspect
    assert_match(/sets a local/, kind(rows, "blocker").first["reason"])
  end
end
