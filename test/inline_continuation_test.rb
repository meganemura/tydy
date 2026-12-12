# frozen_string_literal: true

# Continuation markers and ordinary comments are part of the original Ruby.
require "test_helper"

class InlineContinuationTest < Minitest::Test
  include FixtureProject

  def setup
    @copy = Dir.mktmpdir("inline-continuation")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
  end

  def check(annotation, expected, method_type, eol: "\n")
    body = "# rbs_inline: enabled\nmodule Lib\n  class Kept\n    #{annotation}\n    def value = nil\n  end\nend\n".gsub("\n", eol)
    sig = "type tea = Integer\nmodule Lib\n  type tea = String\n  class Kept\n    def value: #{method_type}\n  end\nend\n"
    File.binwrite(File.join(@copy, "lib/items.rb"), body)
    File.binwrite(File.join(@copy, "sig/items.rbs"), sig)
    status, rows, = tydy("inline-type", "Lib::tea", "--write")
    if expected
      assert_equal 0, status, rows.inspect
      assert_equal body.b.sub(annotation.gsub("\n", eol).b, expected.gsub("\n", eol).b), File.binread(File.join(@copy, "lib/items.rb"))
      assert_equal sig.sub("  type tea = String\n", "").sub(method_type, method_type.sub(/tea(?!:)/, "(::String)")), file("sig/items.rbs")
    else
      assert_equal 1, status, rows.inspect
      assert_includes kind(rows, "blocker").first.fetch("reason"), "cannot parse"
      assert_equal body, file("lib/items.rb")
      assert_equal sig, file("sig/items.rbs")
    end
  end

  def test_bounds_and_records_keep_markers
    check("#: [X <\n    #   tea] () -> X?", "#: [X <\n    #   (::String)] () -> X?", "[X < tea] () -> X?")
    check("#: () -> {\n    #   tag: \"🍵\", tea: tea}?", "#: () -> {\n    #   tag: \"🍵\", tea: (::String)}?",
          '() -> {tag: "🍵", tea: tea}?', eol: "\r\n")
  end

  def test_blank_comment_continues_at_rbs_but_stops_colon
    check("# @rbs return:\n    #\n    #   tea?", "# @rbs return:\n    #\n    #   (::String)?", "() -> tea?")
    check("#: () -> tea?\n    #\n    #   tea", "#: () -> (::String)?\n    #\n    #   tea", "() -> tea?")
  end

  def test_less_indented_or_nonadjacent_comments_are_prose
    ["\n    # tea", "\n  #   tea", "\n\n    #   tea"].each do |rest|
      check("# @rbs return: tea?#{rest}", "# @rbs return: (::String)?#{rest}", "() -> tea?")
    end
  end

  def test_a_broken_multiline_type_refuses_both_edits
    check("#: [X <\n    #   tea", nil, "[X < tea] () -> X?")
  end
end
