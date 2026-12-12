# frozen_string_literal: true

require "test_helper"

class MethodLocationTest < Minitest::Test
  include FixtureProject

  SOURCE = <<~'CODE'
    class Parent
      def marker = 0
    end
    class Tray < Parent # 🍵
      def use(value) = value
      def value
        use(1)
      end
      OVERRIDE
      def position = method(:marker).source_location&.last || 0
    end
  CODE

  SIGNATURE = <<~RBS
    class Parent
      def marker: () -> Integer
    end
    class Tray < Parent
      def use: (Integer) -> Integer
      def value: () -> Integer
      def position: () -> Integer
    end
  RBS

  def setup
    @copy = Dir.mktmpdir("tydy")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
    File.write(File.join(@copy, "sig/tray.rbs"), SIGNATURE)
  end

  def extract(source)
    File.binwrite(File.join(@copy, "lib/tray.rb"), source)
    tydy("extract-local", "lib/tray.rb:7", "1", "saved", "--write")
  end

  def test_accepts_the_inherited_location_and_the_inverse_edit
    source = SOURCE.sub("  OVERRIDE\n", "")
    status, rows, = extract(source)

    assert_equal 0, status, rows.inspect
    assert_equal source.sub("    use(1)", "    saved = 1\n    use(saved)"), file("lib/tray.rb")
    status, rows, = tydy("inline-local", "lib/tray.rb:7", "--write")

    assert_equal 0, status, rows.inspect
    assert_equal source, file("lib/tray.rb")
  end

  def test_refuses_an_override_that_would_shift
    source = SOURCE.sub("OVERRIDE", "def marker = 1")
    status, rows, = extract(source)

    assert_equal 1, status, rows.inspect
    assert_empty kind(rows, "edit")
    assert_equal "source_location in lib/tray.rb can observe a moved source line", kind(rows, "blocker").fetch(0)["reason"]
    assert_equal source, file("lib/tray.rb")
  end

  def test_refuses_an_alias_even_when_an_existing_same_named_declaration_is_stable
    source = SOURCE.sub("OVERRIDE", "def different = 1\n  alias marker different")
    status, rows, = extract(source)

    assert_equal 1, status, rows.inspect
    assert_empty kind(rows, "edit")
    assert_equal "cannot identify the declaration for source_location in lib/tray.rb", kind(rows, "blocker").fetch(0)["reason"]
    assert_equal source, file("lib/tray.rb")
  end

  def test_refuses_a_generated_accessor_with_the_same_name
    source = SOURCE.sub("OVERRIDE", "attr_reader :marker")
    status, rows, = extract(source)

    assert_equal 1, status, rows.inspect
    assert_equal "cannot identify the declaration for source_location in lib/tray.rb", kind(rows, "blocker").fetch(0)["reason"]
    assert_equal source, file("lib/tray.rb")
  end
end
