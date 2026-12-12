# frozen_string_literal: true

require "test_helper"

class ClassTypeArgumentsTest < Minitest::Test
  include FixtureProject

  RUBY = <<~'SOURCE'
    class Old
    end
    module Lib
      class Old
      end
      class Kept
        def pick(_label) = nil
        def value
          pick("🍵") # $ Array[Old], ::Old
        end
      end
    end
  SOURCE

  RBS = <<~RBS_SOURCE
    class Old
    end
    module Lib
      class Old
      end
      class Kept
        def pick: [A, B] (String) -> nil
        def value: () -> nil
      end
    end
  RBS_SOURCE

  def setup
    @copy = Dir.mktmpdir("class-type-arguments")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
    File.write(File.join(@copy, "lib/items.rb"), RUBY)
    File.write(File.join(@copy, "sig/items.rbs"), RBS)
  end

  def test_rename_updates_nested_explicit_types_and_leaves_the_root_name
    status, lines, = tydy("class", "Lib::Old", "New", "--write")

    assert_equal 0, status, lines.inspect
    expected = RUBY.sub("  class Old", "  class New").sub("Array[Old]", "Array[::Lib::New]")
    assert_equal expected, file("lib/items.rb")
    assert_equal RBS.sub("  class Old", "  class New"), file("sig/items.rbs")
  end

  def test_delete_refuses_a_reference_from_an_explicit_type_argument
    status, lines, = tydy("delete-class", "Lib::Old", "--write")

    assert_equal 1, status, lines.inspect
    assert_includes kind(lines, "blocker").first.fetch("reason"), "the RBS names ::Lib::Old"
    assert_equal RUBY, file("lib/items.rb")
    assert_equal RBS, file("sig/items.rbs")
  end

  def test_detached_comment_is_not_a_type_argument
    body = RUBY.sub('pick("🍵") # $ Array[Old], ::Old', "# $ Array[Old], ::Old\n      nil")
    File.write(File.join(@copy, "lib/items.rb"), body)

    status, lines, = tydy("class", "Lib::Old", "New", "--write")

    assert_equal 0, status, lines.inspect
    assert_equal body.sub("  class Old", "  class New"), file("lib/items.rb")
  end
end
