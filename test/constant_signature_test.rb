# frozen_string_literal: true

# An unused RBS declaration may be the only evidence of a library
# constant. No Ruby reads or type errors would reveal its deletion.
require "test_helper"

class ConstantSignatureTest < Minitest::Test
  include FixtureProject

  def setup
    @copy = Dir.mktmpdir("tydy")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
    @ruby = "class Jam\nend\nclass Tea\n  NUM = 3\n  def value = NUM\nend\n"
    File.write(File.join(@copy, "lib/tea.rb"), @ruby)
  end

  def signature(members, comment = "日本")
    text = "# #{comment}\nclass Jam\nend\nclass Tea\n  #{members}\n  def value: () -> Integer\nend\n"
    File.write(File.join(@copy, "sig/tea.rbs"), text)
    text
  end

  def test_inlining_keeps_an_adjacent_signature_after_a_multibyte_comment
    before = signature("KEEP: Integer\n  NUM: Integer")
    status, lines, = tydy("inline-constant", "Tea::NUM", "--write")
    assert_equal 0, status, lines.inspect
    assert_equal before.sub("  NUM: Integer\n", ""), file("sig/tea.rbs")
  end

  def test_moving_uses_byte_offsets_for_removal_and_insertion
    before = signature("KEEP: Integer\n  NUM: Integer", "🍀" * 5)
    status, lines, = tydy("move-constant", "Tea::NUM", "Jam", "--write")
    assert_equal 0, status, lines.inspect
    assert_equal before.sub("  NUM: Integer\n", "").sub("class Jam\n", "class Jam\n  NUM: Integer\n"), file("sig/tea.rbs")
  end

  def test_shared_lines_are_left_alone_in_both_directions
    [["KEEP: Integer NUM: Integer", "inline-constant", "Tea::NUM"],
     ["NUM: Integer KEEP: Integer", "move-constant", "Tea::NUM", "Jam"]].each do |members, *command|
      before = signature(members, "tea")
      status, lines, = tydy(*command, "--write")
      assert_equal 1, status, lines.inspect
      assert_empty kind(lines, "edit")
      assert_equal "sig/tea.rbs", kind(lines, "blocker").first.fetch("path")
      assert_equal before, file("sig/tea.rbs")
      assert_equal @ruby, file("lib/tea.rb")
    end
  end
end
