# frozen_string_literal: true

# A deleted class can leave a neighboring class with different RBS
# documentation even when the signatures of every method still agree.
require "test_helper"

class DeleteClassSignatureTest < Minitest::Test
  include FixtureProject

  def setup
    @copy = Dir.mktmpdir("removal")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
    @ruby = "class Gone\nend\nclass Kept\nend\n"
    File.write(File.join(@copy, "lib/items.rb"), @ruby)
  end

  def remove(signature)
    File.write(File.join(@copy, "sig/items.rbs"), signature)
    tydy("delete-class", "Gone", "--write")
  end

  def test_deleting_a_class_keeps_the_next_class_undecorated
    status, lines, = remove("# Doc\n%a{gone}\nclass Gone\nend\nclass Kept\nend\n")
    assert_equal 0, status, lines.inspect
    assert_equal "class Kept\nend\n", file("lib/items.rb")
    assert_equal "class Kept\nend\n", file("sig/items.rbs")
  end

  def test_multibyte_comments_and_same_line_annotations
    status, lines, = remove("# 日本🍀\n%a{価格} class Gone\nend\n# Keep\nclass Kept\nend\n")
    assert_equal 0, status, lines.inspect
    assert_equal "# Keep\nclass Kept\nend\n", file("sig/items.rbs")
  end

  def test_two_cuts_cannot_both_consume_the_same_blank_line
    kept = "## Keep\nclass Kept\nend\n"
    status, lines, = remove("class Gone\nend\n\nclass Gone\nend\n#{kept}")
    assert_equal 0, status, lines.inspect
    assert_equal kept, file("sig/items.rbs")
    assert_equal "# Keep\n", RBS::Parser.parse_signature(file("sig/items.rbs")).last.first.comment.string
  end

  def test_external_references_and_shared_lines_refuse
    [["# 🍀\nclass Gone\nend\nclass Kept\n  @item: Gone\nend\n", 5],
     ["class Gone end class Kept end\n", 1],
     ["%a{ticket}\n# separate\nclass Gone\nend\nclass Kept\nend\n", 3]].each do |signature, line|
      status, lines, = remove(signature)
      assert_equal 1, status, lines.inspect
      assert_equal ["sig/items.rbs", line], kind(lines, "blocker").fetch(0).values_at("path", "line")
      assert_equal @ruby, file("lib/items.rb")
      assert_equal signature, file("sig/items.rbs")
    end
  end
end
