# frozen_string_literal: true

require "test_helper"

class ExtractTypeAssertionTest < Minitest::Test
  include FixtureProject

  SOURCE = <<~CODE
    class Tray
      def values = [1]
      def consume(value) = value
      def value
        BODY
      end
    end
  CODE

  SIGNATURE = <<~RBS
    class Tray
      def values: () -> Array[Integer]
      def consume: (Array[String | Integer]) -> Array[String | Integer]
      def value: () -> Array[String | Integer]
    end
  RBS

  def setup
    @copy = Dir.mktmpdir("tydy")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
    File.write(File.join(@copy, "sig/tray.rbs"), SIGNATURE)
  end

  def extraction(source, line, expression)
    path = File.join(@copy, "lib/tray.rb")
    File.binwrite(path, source)
    status, rows, = tydy("extract-local", "lib/tray.rb:#{line}", expression, "saved", "--write")
    [status, rows, File.binread(path)]
  end

  def test_moves_the_assertion_with_an_array_or_call
    ["[1]", "values()"].each do |expression|
      source = SOURCE.sub("BODY", "consume(\n      #{expression} #: Array[String | Integer]\n    )")
      status, rows, actual = extraction(source, 6, expression)

      assert_equal 0, status, rows.inspect
      assert_equal %w[written checked], rows.last.fetch("result").values_at("verdict", "proof")
      expected = source.sub("    consume(\n      #{expression} #: Array[String | Integer]",
                            "    saved = #{expression} #: Array[String | Integer]\n    consume(\n      saved")
      assert_equal expected, actual
    end
  end

  def test_round_trips_the_assertion_with_an_array_or_call
    ["[1]", "values()"].each do |expression|
      source = SOURCE.sub("BODY", "consume(\n      #{expression} #: Array[String | Integer]\n    )")
      status, rows, = extraction(source, 6, expression)
      assert_equal 0, status, rows.inspect

      status, rows, = tydy("inline-local", "lib/tray.rb:5", "--write")

      assert_equal 0, status, rows.inspect
      assert_equal source, File.binread(File.join(@copy, "lib/tray.rb"))
    end
  end

  def test_refuses_to_move_a_read_assertion_onto_the_value
    source = SOURCE.sub("BODY", "saved = [1]\n    consume(\n      saved #: Array[String | Integer]\n    )")
    path = File.join(@copy, "lib/tray.rb")
    File.binwrite(path, source)

    status, rows, = tydy("inline-local", "lib/tray.rb:5", "--write")

    assert_equal 1, status, rows.inspect
    assert_equal "inlining could change where a type assertion attaches", kind(rows, "blocker").fetch(0)["reason"]
    assert_empty kind(rows, "edit")
    assert_equal source, File.binread(path)
  end

  def test_keeps_an_existing_assertion_on_the_outer_call
    source = SOURCE.sub("BODY", "saved = [1]\n    consume(saved) #: Array[String | Integer]")
    path = File.join(@copy, "lib/tray.rb")
    File.binwrite(path, source)

    status, rows, = tydy("inline-local", "lib/tray.rb:5", "--write")

    assert_equal 0, status, rows.inspect
    assert_equal source.sub("    saved = [1]\n    consume(saved)", "    consume([1])"), File.binread(path)
  end

  def test_refuses_to_activate_a_crlf_assertion
    source = "saved = 1\r\nsaved #: Integer\r\n"
    path = File.join(@copy, "lib/tray.rb")
    File.binwrite(path, source)

    status, rows, = tydy("inline-local", "lib/tray.rb:1", "--write")

    assert_equal 1, status, rows.inspect
    assert_equal "inlining could change where a type assertion attaches", kind(rows, "blocker").fetch(0)["reason"]
    assert_empty kind(rows, "edit")
    assert_equal source, File.binread(path)
  end

  def test_leaves_the_source_intact_when_the_assertion_can_belong_to_an_enclosing_call
    source = SOURCE.sub("BODY", "consume([1]) #: Array[String | Integer]")
    status, rows, actual = extraction(source, 5, "[1]")

    assert_equal 1, status, rows.inspect
    assert_equal "cannot preserve the type assertion during extraction", kind(rows, "blocker").fetch(0)["reason"]
    assert_equal source, actual
  end

  def test_does_not_move_an_assertion_after_a_crlf
    source = SOURCE.sub("BODY", "consume(\n      [1] #: Array[String | Integer]\n    )").gsub("\n", "\r\n")
    status, rows, actual = extraction(source, 6, "[1]")

    assert_equal 1, status, rows.inspect
    assert_equal "cannot preserve the type assertion during extraction", kind(rows, "blocker").fetch(0)["reason"]
    assert_equal source, actual
  end
end
