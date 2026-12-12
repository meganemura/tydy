# frozen_string_literal: true

require "test_helper"

class ExtractMultilineTypeTest < Minitest::Test
  include FixtureProject

  SIGNATURE = <<~RBS
    class CatalogParser
      def process: () -> [
        "# 🍀",
        Array[String | Integer]
      ] # Keep this.
      # Documentation for other.
      def other: () -> nil
    end
  RBS

  def extract(source)
    tydy()
    File.binwrite(File.join(@copy, "sig/catalog.rbs"), source)
    tydy("extract-type", "sig/catalog.rbs:2:22", "annotation_result", "--write")
  end

  def test_keeps_surrounding_comments_and_expands_the_tuple_again
    source = SIGNATURE.gsub("\n", "\r\n")
    status, rows, = extract(source)

    assert_equal 0, status, rows.inspect
    tuple = '[ "# 🍀", ::Array[::String | ::Integer] ]'
    selected = "[\r\n    \"# 🍀\",\r\n    Array[String | Integer]\r\n  ]"
    extracted = source.sub(selected, "annotation_result")
      .sub("class CatalogParser\r\n", "class CatalogParser\r\n  type annotation_result = #{tuple}\r\n")
    assert_equal extracted, file("sig/catalog.rbs")
    status, rows, = tydy("inline-type", "CatalogParser::annotation_result", "--write")
    assert_equal 0, status, rows.inspect
    assert_equal source.sub(selected, "(#{tuple})"), file("sig/catalog.rbs")
  end

  def test_refuses_to_discard_a_comment_inside_the_selection
    source = SIGNATURE.sub("    Array[String", "    # Explain the payload.\n    Array[String")
    status, rows, = extract(source)

    assert_equal 1, status, rows.inspect
    assert_includes kind(rows, "blocker").first.fetch("reason"), "the selected type contains a comment"
    assert_equal source, file("sig/catalog.rbs")
  end
end
