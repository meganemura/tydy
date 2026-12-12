# frozen_string_literal: true

require "test_helper"

class ExtractTypeImportTest < Minitest::Test
  include FixtureProject

  SIGNATURE = <<~RBS
    use DataTools::Node as Input
    module DataTools
      class Node
      end
    end
    class CatalogParser <
      Object
      # 🍀 remains attached to process.
      def process: (Input | String) -> nil
    end
  RBS

  def setup
    tydy()
  end

  def extract(source)
    File.binwrite(File.join(@copy, "sig/catalog.rbs"), source)
    row = source.lines.find_index { _1.include?("Input |") } or raise "type location is missing"
    column = source.lines.fetch(row).index("Input |") or raise "type location is missing"
    tydy("extract-type", "sig/catalog.rbs:#{row + 1}:#{column + 1}", "body_node", "--write")
  end

  def test_extract_and_inline_under_a_multiline_superclass_and_import
    source = SIGNATURE.gsub("\n", "\r\n")
    status, rows, = extract(source)
    assert_equal 0, status, rows.inspect
    expected = source.sub("  Object\r\n", "  Object\r\n  type body_node = ::DataTools::Node | ::String\r\n")
      .sub("Input | String", "::CatalogParser::body_node")
    assert_equal expected, file("sig/catalog.rbs")

    status, rows, = tydy("inline-type", "CatalogParser::body_node", "--write")
    assert_equal 0, status, rows.inspect
    assert_equal source.sub("Input | String", "(::DataTools::Node | ::String)"), file("sig/catalog.rbs")
  end

  def test_refuses_a_header_sharing_a_line_with_a_member
    source = SIGNATURE.sub("  Object\n", "  Object def previous: () -> nil\n")
    status, rows, = extract(source)

    assert_equal 1, status, rows.inspect
    assert_includes kind(rows, "blocker").first.fetch("reason"), "header has no separate insertion line"
    assert_equal source, file("sig/catalog.rbs")
  end

  def test_refuses_an_existing_import_spelling
    source = SIGNATURE.sub("use DataTools::Node as Input", "use DataTools::Node as Input, CatalogParser::old_type as body_node")
      .sub("# 🍀 remains", "type old_type = String\n  # 🍀 remains")
    status, rows, = extract(source)

    assert_equal 1, status, rows.inspect
    assert_includes kind(rows, "blocker").first.fetch("reason"), "may shadow an existing name"
    assert_equal source, file("sig/catalog.rbs")
  end

  def test_refuses_a_type_argument_that_could_bind_to_the_new_alias
    File.write(File.join(@copy, "tasks.rake"), <<~RUBY)
      class CatalogParser
        load_source() # $ body_node
      end
    RUBY
    status, rows, = extract(SIGNATURE)

    assert_equal 1, status, rows.inspect
    assert_includes kind(rows, "blocker").first.fetch("reason"), "may shadow an existing name"
    assert_equal SIGNATURE, file("sig/catalog.rbs")
  end
end
