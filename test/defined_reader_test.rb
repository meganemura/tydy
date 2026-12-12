# frozen_string_literal: true

# A new private method can affect an untouched availability check.
require "test_helper"

class DefinedReaderTest < Minitest::Test
  include FixtureProject

  def check(probe, reason, local: false, extra: nil, extract: false)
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
    command = extract ? ["extract", "lib/ticket.rb:3", "title"] : ["encapsulate", "Ticket", "@title"]
    status, rows, = tydy(*command, "--write")
    if reason
      assert_equal 1, status, rows.inspect
      blocker = kind(rows, "blocker").fetch(0)
      assert_equal reason, blocker["reason"]
      assert_equal extra ? "other.rb" : "lib/ticket.rb", blocker["path"]
      assert_equal extra ? 2 : 6, blocker["line"]
      assert blocker["fix"]
      assert_equal extra, file("other.rb") if extra
      assert_equal source, file("lib/ticket.rb")
      assert_equal signature, file("sig/ticket.rbs")
    else
      assert_equal 0, status, rows.inspect
      assert_includes file("lib/ticket.rb"), "def label\n    title\n"
      assert_includes file("lib/ticket.rb"), probe
    end
  end

  def test_method_extraction_cannot_change_a_probe_outside_the_selection
    check("defined?(title)", "defined? observes whether title exists", extract: true)
  end

  def test_method_extraction_reports_the_probe_in_the_subclass_file
    check("defined?(label)", "defined? observes whether title exists", extract: true,
          extra: "class Pass < Ticket\n  def probe = defined?(title)\nend\n")
  end

  def test_method_extraction_preserves_an_untouched_field_probe
    check("defined?(@title)", nil, extract: true)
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
