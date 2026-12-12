# frozen_string_literal: true

# Method availability can change without an executed or typed send.
require "test_helper"

class DefinedMethodTest < Minitest::Test
  include FixtureProject

  def probe(expression, *command)
    @copy = Dir.mktmpdir("defined")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
    source = <<~CODE
      class Ticket
        def pair(name)
          name
        end
        def run
          #{expression}
        end
      end
    CODE
    signature = "class Ticket\n  def pair: (String) -> String\n  def run: () -> String?\nend\n"
    File.write(File.join(@copy, "lib/ticket.rb"), source)
    File.write(File.join(@copy, "sig/ticket.rbs"), signature)
    status, rows, = tydy(*command)
    if status == 1
      assert_equal source, file("lib/ticket.rb")
      assert_equal signature, file("sig/ticket.rbs")
      refute kind(rows, "result").first.key?("proof")
      assert kind(rows, "blocker").first["fix"]
    end
    [status, rows]
  end

  def test_rename_cannot_leave_a_stale_availability_check
    status, rows = probe('defined?(pair("tea"))', "rename", "Ticket#pair", "title", "--write")
    assert_equal 1, status, rows.inspect
    assert_equal "defined? observes whether pair exists", kind(rows, "blocker").first["reason"]
  end

  def test_rename_cannot_turn_a_missing_method_into_an_answer
    status, rows = probe('defined?(self.title("tea"))', "rename", "Ticket#pair", "title", "--write")
    assert_equal 1, status, rows.inspect
    assert_equal "defined? observes whether title exists", kind(rows, "blocker").first["reason"]
  end

  def test_a_nested_send_in_defined_is_also_observed
    status, rows = probe('defined?(pair("tea").size)', "refs", "Ticket#pair")
    assert_equal 1, status, rows.inspect
    assert_equal false, kind(rows, "result").first["complete"]
  end

  def test_delete_cannot_remove_an_observed_method
    status, rows = probe('defined? pair("tea")', "delete", "Ticket#pair", "--write")
    assert_equal 1, status, rows.inspect
  end

  def test_inline_cannot_remove_an_observed_method
    status, rows = probe('defined?(self.pair("tea"))', "inline", "Ticket#pair", "--write")
    assert_equal 1, status, rows.inspect
  end

  def test_an_unrelated_name_is_unchanged
    status, rows = probe('defined?(other("tea"))', "rename", "Ticket#pair", "title", "--write")
    assert_equal 0, status, rows.inspect
    assert_equal "proven", kind(rows, "result").first["proof"]
    assert_includes file("lib/ticket.rb"), 'defined?(other("tea"))'
  end
end
