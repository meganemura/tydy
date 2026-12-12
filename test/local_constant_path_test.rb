# frozen_string_literal: true

# A constant path can evaluate a method before it reads the constant.
require "test_helper"

class LocalConstantPathTest < Minitest::Test
  include FixtureProject

  def setup
    @copy = Dir.mktmpdir("tydy")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
    File.write(File.join(@copy, "sig/label.rbs"), <<~RBS)
      class Product
        VALUE: String
        class Tag
          VALUE: String
        end
      end
      class Label
        def provider: () -> singleton(Product)
        def value: () -> String
        def create: () -> String
      end
    RBS
  end

  def transform(body, extract: false)
    source = <<~CODE
      class Product
        VALUE = "Tea"
        class Tag
          VALUE = "Tag"
        end
      end
      class Label
        def provider
          Product
        end
        def value
          "Label"
        end
        def create
          #{body}
        end
      end
    CODE
    File.write(File.join(@copy, "lib/label.rb"), source)
    at = "lib/label.rb:15"
    args = extract ? ["extract-local", at, "value", "text"] : ["inline-local", at]
    status, lines, = tydy(*args, "--write")
    [status, lines, source]
  end

  def assert_refused(body, extract: false)
    status, lines, source = transform(body, extract: extract)
    assert_equal 1, status, lines.inspect
    assert_empty kind(lines, "edit")
    assert_equal source, file("lib/label.rb")
    blocker = kind(lines, "blocker").fetch(0)
    assert blocker["fix"]
    blocker["reason"]
  end

  def test_repetition_checks_the_root_even_through_nested_constants
    reason = assert_refused("text = provider::Tag::VALUE\n    text + text")
    assert_match(/constant's parent/, reason)
  end

  def test_an_inline_cannot_cross_a_computed_parent
    reason = assert_refused("text = value\n    provider::VALUE + text")
    assert_match(/other code runs/, reason)
  end

  def test_an_extraction_cannot_cross_a_computed_parent
    reason = assert_refused("provider::VALUE + value", extract: true)
    assert_match(/other code runs/, reason)
  end

  def test_a_single_immediate_read_keeps_the_computed_parent
    status, lines, = transform("text = provider::VALUE\n    text.upcase")
    assert_equal 0, status, lines.inspect
    assert_includes file("lib/label.rb"), "provider::VALUE.upcase"
  end

  def test_a_relative_path_with_a_static_root_can_be_repeated
    status, lines, = transform("text = Product::Tag::VALUE\n    text + text")
    assert_equal 0, status, lines.inspect
    assert_includes file("lib/label.rb"), "Product::Tag::VALUE + Product::Tag::VALUE"
  end

  def test_a_constant_read_alone_is_not_an_assignment
    reason = assert_refused("Product::Tag::VALUE")
    assert_equal "no statement on this line sets a local variable", reason
  end

  def test_static_absolute_paths_can_still_be_repeated
    status, lines, = transform("text = ::Product::Tag::VALUE\n    text + text")
    assert_equal 0, status, lines.inspect
    assert_includes file("lib/label.rb"), "::Product::Tag::VALUE + ::Product::Tag::VALUE"
  end
end
