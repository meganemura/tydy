# frozen_string_literal: true

# Adding a reader must keep RBS comments and annotations on their
# original members, even when those members' types stay the same.
require "test_helper"

class ReaderSignatureTest < Minitest::Test
  include FixtureProject

  def setup
    @copy = Dir.mktmpdir("reader")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
    @ruby = "class Tea\n  def value = @title\nend\n"
    File.write(File.join(@copy, "lib/tea.rb"), @ruby)
  end

  def encapsulate(signature)
    File.write(File.join(@copy, "sig/tea.rbs"), signature)
    tydy("encapsulate", "Tea", "@title", "--write")
  end

  def test_multibyte_text_does_not_detach_metadata
    before = "# 日本🍀\nclass Tea\n  @title: String?\n  # Public value\n  %a{ticket}\n  def value: () -> String?\nend\n"
    status, lines, = encapsulate(before)
    assert_equal 0, status, lines.inspect
    after = file("sig/tea.rbs")
    assert_equal before.sub("end\n", "  private def title: () -> ::String?\nend\n"), after
    methods = RBS::Parser.parse_signature(after).last.first.members.grep(RBS::AST::Members::MethodDefinition)
    assert_equal [[:value, ["ticket"], "Public value\n"], [:title, [], nil]],
                 methods.map { |member| [member.name, member.annotations.map(&:string), member.comment&.string] }
  end

  def test_trailing_comments_do_not_document_the_new_reader
    before = "class Tea\n  @title: String?\n  def value: () -> String?\n  # Keep\n  # here\nend # Tea\n"
    status, lines, = encapsulate(before)
    assert_equal 0, status, lines.inspect
    after = file("sig/tea.rbs")
    assert_equal before.sub("  # Keep", "  private def title: () -> ::String?\n  # Keep"), after
    reader = RBS::Parser.parse_signature(after).last.first.members.last
    assert_equal :title, reader.name
    assert_nil reader.comment
  end

  def test_a_multiline_literal_can_end_with_a_comment_like_line
    ruby = @ruby.sub("end\n", "  def label = \"first\n  # last\"\nend\n")
    File.write(File.join(@copy, "lib/tea.rb"), ruby)
    before = "class Tea\n  @title: String?\n  def value: () -> String?\n  def label: () -> \"first\n  # last\"\n  # Tail\nend\n"
    status, lines, = encapsulate(before)
    assert_equal 0, status, lines.inspect
    after = file("sig/tea.rbs")
    assert_equal before.sub("  # Tail", "  private def title: () -> ::String?\n  # Tail"), after
    [before, after].each do |signature|
      label = RBS::Parser.parse_signature(signature).last.first.members.find { _1.name == :label }
      assert_equal "first\n  # last", label.overloads.first.method_type.type.return_type.literal
    end
  end

  def test_shared_end_leaves_both_files_untouched
    before = "class Tea\n  @title: String?\n  %a{ticket}\n  def value: () -> String? end\n"
    status, lines, = encapsulate(before)
    assert_equal 1, status, lines.inspect
    assert_empty kind(lines, "edit")
    assert_equal ["sig/tea.rbs", 4], kind(lines, "blocker").first.values_at("path", "line")
    assert_equal before, file("sig/tea.rbs")
    assert_equal @ruby, file("lib/tea.rb")
  end
end
