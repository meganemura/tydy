# frozen_string_literal: true

# In RBS the name may end before the header does, or a member's
# annotation may already have started on the same line.
require "test_helper"

class ConstantHeaderTest < Minitest::Test
  include FixtureProject

  def setup
    @copy = Dir.mktmpdir("header")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
  end

  def check(ruby_header, signature_header, move: false, refused: false)
    ruby = "#{ruby_header}\n  def value = #{move ? 'Jar::NUM' : '3'}\nend\n"
    ruby += "class Jar\n  NUM = 3\nend\n" if move
    head = "# #{refused ? 'label' : '日本語の見出し🍀'}\n#{signature_header}\n"
    tail = "  def value: () -> Integer\nend\n"
    before = head + tail
    before += "class Jar\n  # Count\n  %a{unit}\n  NUM: Integer\nend\n" if move
    File.write(File.join(@copy, "lib/tea.rb"), ruby)
    File.write(File.join(@copy, "sig/tea.rbs"), before)
    command = move ? %w[move-constant Jar::NUM Tea] : %w[extract-constant lib/tea.rb:2 3 NUM]
    status, lines, = tydy(*command, "--write")
    if refused
      assert_equal 1, status, lines.inspect
      assert_empty kind(lines, "edit")
      assert_equal "sig/tea.rbs", kind(lines, "blocker").first.fetch("path")
      assert_equal before, file("sig/tea.rbs")
      assert_equal ruby, file("lib/tea.rb")
    else
      assert_equal 0, status, lines.inspect
      expected = move ? "  # Count\n  %a{unit}\n  NUM: ::Integer\n" : "  NUM: Integer\n"
      assert_equal head + expected + tail + (move ? "class Jar\nend\n" : ""), file("sig/tea.rbs")
    end
  end

  def test_insertions_leave_header_line_annotations_on_the_existing_member
    [false, true].each do |move|
      check("class Tea", "class Tea %a{ticket}", move: move, refused: true)
    end
  end

  def test_complete_header_includes_type_parameters_and_superclass
    check("class Tea", "class Tea[\n  A\n] # parameters")
    check("class Tea < Array", "class Tea\n  < Array[\n      Integer\n    ]", move: true)
  end

  def test_module_self_types_and_header_comments
    check("module Tea", "module Tea\n  : Object")
    check("class Tea", "class Tea # comment", move: true)
  end
end
