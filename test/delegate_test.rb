# frozen_string_literal: true

require_relative "test_helper"

class DelegateTest < Minitest::Test
  include FixtureProject

  def delegate(*flags, name: "line_count")
    tydy("delegate", "Cart#lines", "size", "--as", name, *flags)
  end

  def change(path, from, to)
    tydy unless @copy
    File.write(File.join(@copy, path), file(path).sub(from, to))
  end

  def test_checks_the_body_and_lists_both_callers_without_writing
    status, lines, = delegate
    assert_equal 0, status
    assert_equal [124, 142], kind(lines, "candidate").map { _1.fetch("line") }
    assert_equal ["cart.line_count"], kind(lines, "candidate").map { _1.fetch("to") }.uniq
    result = lines.last.fetch("result")
    assert_equal %w[::Cart#lines ::Array#size], result.fetch("declarations")
    assert_equal "def line_count = self.lines.size", result.fetch("ruby")
    assert_equal "def line_count: () -> ::Integer", result.fetch("rbs")
    assert_includes result.fetch("impact"), "respond_to?"
    %w[lib/shop.rb sig/shop.rbs].each { assert_equal original(_1), file(_1) }
  end

  def test_substitutes_type_arguments_and_separates_same_named_calls
    change("lib/shop.rb", "cart.lines.size * gap", "cart.lines.reverse.size * gap")
    change("lib/shop.rb", "    cart.lines.size\n", "    cart.lines.reverse.size\n")
    change("lib/shop.rb", "class Box\n", "class Box\n  def lines = [1]\n  def copy = lines.reverse\n  def other(box) = box.lines.reverse\n")
    change("sig/shop.rbs", "class Box\n", "class Box\n  def lines: () -> Array[Integer]\n  def copy: () -> Array[Integer]\n  def other: (Box) -> Array[Integer]\n")
    status, lines, = tydy("delegate", "Cart#lines", "reverse", "--as", "reverse_lines")
    assert_equal 0, status
    assert_equal ["cart.lines.reverse"] * 2, kind(lines, "candidate").map { _1.fetch("from") }
    assert_equal "def reverse_lines: () -> ::Array[::Line]", lines.last.dig("result", "rbs")
  end

  def test_rejects_unsafe_chains_without_losing_the_good_one
    change("lib/shop.rb", "    cart.lines.size\n", <<~RUBY)
      cart&.lines.size
      cart.lines&.size
      cart.lines(puts("side effect")).size
      cart.lines.size { puts("side effect") }
      cart.lines.size(2)
    RUBY
    status, lines, = delegate
    assert_equal 0, status
    assert_equal 1, kind(lines, "candidate").size
    assert_equal 5, kind(lines, "excluded").size
  end

  def test_rejects_nullable_intermediate
    change("sig/shop.rbs", "def lines: () -> Array[Line]", "def lines: () -> Array[Line]?")
    assert_equal 1, delegate.first
  end

  def test_refuses_existing_and_inherited_names
    assert_equal 1, delegate(name: "sum").first
    assert_equal 1, delegate(name: "to_s").first
    change("lib/shop.rb", "class Cart\n", "class Cart\n  def line_count = 900\n")
    assert_equal 1, delegate.first
  end

  def test_refuses_a_subclass_even_without_an_override
    change("lib/shop.rb", "class Report", "class SmallCart < Cart\nend\nclass Report")
    change("sig/shop.rbs", "class Report", "class SmallCart < Cart\nend\nclass Report")
    status, lines, = delegate
    assert_equal 1, status
    assert_includes kind(lines, "blocker").first.fetch("reason"), "subclasses"
  end

  def test_refuses_protected_ruby_despite_public_rbs
    change("lib/shop.rb", "  def lines\n", "  protected\n  def lines\n")
    assert_equal 1, delegate.first
  end

  def test_refuses_dynamic_and_refined_dispatch
    change("lib/shop.rb", "class Cart\n", "class Cart\n  def method_missing(*) = 1\n")
    assert_equal 1, delegate.first
    change("lib/shop.rb", "  def method_missing(*) = 1", "  using MyRefinement")
    assert_equal 1, delegate.first
  end

  def test_accepts_a_public_reader_next_to_a_private_helper
    change("lib/shop.rb", "  def lines\n", "  attr_reader :lines\n  private\n  def build_lines\n")
    change("sig/shop.rbs", "def lines: () -> Array[Line]", "attr_reader lines: Array[Line]")
    assert_equal 0, delegate.first
    change("lib/shop.rb", "  attr_reader :lines", "  attr_reader :lines, :line_count")
    assert_equal 1, delegate.first
  end

  def test_rejects_a_model_with_possible_dynamic_attributes
    change("lib/shop.rb", "class Cart\n", "class ApplicationRecord\nend\nclass Cart < ApplicationRecord\n")
    change("sig/shop.rbs", "class Cart\n", "class ApplicationRecord\nend\nclass Cart < ApplicationRecord\n")
    status, lines, = delegate
    assert_equal 1, status
    assert_includes kind(lines, "blocker").first.fetch("reason"), "Rails"
  end

  def test_execution_preserves_order_and_exceptions_but_changes_the_public_api
    _, lines, = delegate
    body = lines.last.fetch("result").fetch("ruby")
    cart = Class.new do
      attr_reader :log

      def initialize
        @log = []
      end

      def lines
        @log << :lines
        raise "second read" if @log.length > 1
        log = @log
        Object.new.tap { |o| o.define_singleton_method(:size) { log << :size; 2 } }
      end
    end
    refute cart.new.respond_to?(:line_count)
    before = cart.new
    assert_equal 2, before.lines.size
    error = assert_raises(RuntimeError) { before.lines.size }
    cart.class_eval(body)
    after = cart.new
    assert_respond_to after, :line_count
    assert_equal 2, after.line_count
    assert_equal error.message, assert_raises(RuntimeError) { after.line_count }.message
    assert_equal [:lines, :size, :lines], before.log
    assert_equal before.log, after.log
  end

  def test_usage_rejects_writes_and_stale_calls
    assert_equal 2, delegate("--write").first
    assert_equal 2, delegate("--calls", "none.json").first
    assert_equal 2, tydy("delegate", "Cart#lines", "size").first
    assert_equal 2, tydy("delegate", "Cart.lines", "size", "--as", "line_count").first
    assert_equal 2, delegate(name: "x.y").first
    %w[lib/shop.rb sig/shop.rbs].each { assert_equal original(_1), file(_1) }
  end
end
