# frozen_string_literal: true

require "test_helper"

# A type check cannot distinguish two String objects from two uses of one object.
class InlineLocalStringTest < Minitest::Test
  include FixtureProject

  def setup
    @copy = Dir.mktmpdir("tydy")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
  end

  def inline(body, type: "String", header: "")
    source = header + <<~RUBY
      class Label
        def create
          text = "Tea"
          #{body}
        end
      end
    RUBY
    File.write(File.join(@copy, "lib/label.rb"), source)
    File.write(File.join(@copy, "sig/label.rbs"), "class Label\n  def create: () -> #{type}\nend\n")
    status, lines, = tydy("inline-local", "lib/label.rb:#{3 + header.count("\n")}", "--write")
    [status, lines, source]
  end

  def test_refuses_to_duplicate_a_mutated_string
    status, lines, before = inline("text << \"!\"\n    text")
    assert_equal 1, status, lines.inspect
    assert_equal ["inlining text may create a different string at each read"], kind(lines, "blocker").map { _1["reason"] }
    assert_empty kind(lines, "edit")
    assert_equal before, file("lib/label.rb")
  end

  def test_one_read_inside_a_block_can_allocate_more_than_once
    status, lines, before = inline("[1, 2].map { text }", type: "Array[String]", header: "# frozen_string_literal: false\n")
    assert_equal 1, status, lines.inspect
    assert_equal before, file("lib/label.rb")
  end

  def test_one_immediate_read_keeps_a_single_allocation
    status, lines, = inline("text.upcase")
    assert_equal 0, status, lines.inspect
    assert_includes file("lib/label.rb"), '"Tea".upcase'
  end

  def test_frozen_literals_can_still_be_repeated
    status, lines, = inline("text + text", header: "# frozen_string_literal: true\n")
    assert_equal 0, status, lines.inspect
    assert_includes file("lib/label.rb"), '"Tea" + "Tea"'
  end
end
