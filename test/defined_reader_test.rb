# frozen_string_literal: true

# Encapsulation can alter both an edited probe and an untouched one.
require "test_helper"

class DefinedReaderTest < Minitest::Test
  include FixtureProject

  def check(probe, reason, local: false, extra: nil)
    @copy = Dir.mktmpdir("defined")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
    source = <<~CODE
      class Ticket
        def label
          @title
        end
        def run#{local ? "(title)" : ""}
          #{probe}
        end
      end
    CODE
    signature = <<~RBS
      class Ticket
        @title: String?
        def label: () -> String?
        def run: (#{local ? "String" : ""}) -> String?
      end
    RBS
    File.write(File.join(@copy, "lib/ticket.rb"), source)
    File.write(File.join(@copy, "sig/ticket.rbs"), signature)
    File.write(File.join(@copy, "other.rb"), extra) if extra
    status, rows, = tydy("encapsulate", "Ticket", "@title", "--write")
    if reason
      assert_equal 1, status, rows.inspect
      blocker = kind(rows, "blocker").fetch(0)
      assert_equal reason, blocker["reason"]
      assert_equal extra ? "other.rb" : "lib/ticket.rb", blocker["path"]
      assert blocker["fix"]
      assert_equal source, file("lib/ticket.rb")
      assert_equal signature, file("sig/ticket.rbs")
    else
      assert_equal 0, status, rows.inspect
      assert_includes file("lib/ticket.rb"), "def label\n    title\n"
      assert_includes file("lib/ticket.rb"), probe
    end
  end

  def test_reader_cannot_replace_an_observed_instance_variable
    check("defined?(@title)", "defined? observes @title as an instance variable")
  end

  def test_reader_cannot_make_an_absent_method_available
    check("defined?(title)", "defined? observes whether title exists")
  end

  def test_reader_cannot_make_a_nested_call_available
    check("defined?(title().to_s)", "defined? observes whether title exists")
  end

  def test_an_unchecked_subclass_inherits_the_reader
    check("defined?(label)", "defined? observes whether title exists",
          extra: "class Pass < Ticket\n  def probe = defined?(title)\nend\n")
  end

  def test_a_local_of_the_same_name_is_not_a_send
    check("defined?(title)", nil, local: true)
  end

  def test_an_unrelated_method_can_still_be_probed
    check("defined?(label)", nil)
  end
end
