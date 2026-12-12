# frozen_string_literal: true

# An assignment inserted before a postfix body would escape its guard.
require "test_helper"

class ExtractLocalModifierTest < Minitest::Test
  include FixtureProject

  def setup
    @copy = Dir.mktmpdir("tydy")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
    File.write(File.join(@copy, "sig/tea_label.rbs"), <<~RBS)
      class TeaLabel
        def test: () -> String?
        def probe: () -> String?
        def allowed: () -> bool
      end
    RBS
  end

  def extract(body, value: "probe", line: 3)
    text = <<~CODE
      class TeaLabel
        def test
          #{body}
        end
        def probe
          raise "ran"
        end
        def allowed
          false
        end
      end
    CODE
    File.write(File.join(@copy, "lib/tea_label.rb"), text)
    status, rows, = tydy("extract-local", "lib/tea_label.rb:#{line}", value, "chosen", "--write")
    [status, rows, text]
  end

  def test_body_of_a_modifier_is_not_a_statement_boundary
    ["if allowed", "unless !allowed", "while allowed", "until !allowed"].each do |guard|
      status, rows, text = extract("probe&.upcase #{guard}")
      assert_equal 1, status, rows.inspect
      assert_match(/skip or repeat/, kind(rows, "blocker").fetch(0).fetch("reason"))
      assert_empty kind(rows, "edit")
      assert_equal text, file("lib/tea_label.rb")
    end
  end

  def test_a_multiline_body_keeps_the_assignment_inside_the_guard
    status, rows, = extract("if allowed\n      probe&.upcase\n    end", line: 4)
    assert_equal 0, status, rows.inspect
    assert_includes file("lib/tea_label.rb"), "if allowed\n      chosen = probe\n      chosen&.upcase"
  end

  def test_predicates_run_once_for_a_branch_and_can_repeat_for_a_loop
    status, rows, = extract("probe&.upcase if allowed", value: "allowed")
    assert_equal 0, status, rows.inspect
    assert_includes file("lib/tea_label.rb"), "chosen = allowed\n    probe&.upcase if chosen"
    status, rows, text = extract("probe&.upcase while allowed", value: "allowed")
    assert_equal 1, status, rows.inspect
    assert_equal text, file("lib/tea_label.rb")
  end
end
