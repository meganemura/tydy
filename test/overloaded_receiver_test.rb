# frozen_string_literal: true

require "test_helper"

class OverloadedReceiverTest < Minitest::Test
  include FixtureProject

  def dispatch(index, other: "Pouch", receiver: "pick(#{index})", message: "parcel_cost")
    copy
    File.write(File.join(@copy, "lib/dispatch.rb"), <<~RUBY)
      class Carton
        def parcel_cost = 500
      end
      class Pouch
        def parcel_cost = 200
      end
      class DispatchDesk
        def pick(value)
          value.is_a?(String) ? Carton.new : #{other}.new
        end
        def price(flag, value)
          #{receiver}.#{message}
        end
      end
    RUBY
    File.write(File.join(@copy, "sig/dispatch.rbs"), <<~RBS)
      class Carton
        def parcel_cost: () -> Integer
      end
      class Pouch
        def parcel_cost: () -> Integer
      end
      class DispatchDesk
        def pick: (String) -> Carton
                | (Integer) -> #{other}
        def price: (bool, untyped) -> Integer
      end
    RBS
  end

  def test_an_unknown_argument_can_change_which_parcel_cost_runs
    dispatch("flag ? value : 1")
    before = [file("lib/dispatch.rb"), file("sig/dispatch.rbs")]
    status, rows, = tydy("rename", "Carton#parcel_cost", "delivery_price", "--write")
    assert_equal 1, status, rows.inspect
    assert_equal "refused", rows.last.dig("result", "verdict")
    assert_equal before, [file("lib/dispatch.rb"), file("sig/dispatch.rbs")]
    assert_includes kind(rows, "blocker").first.fetch("reason"), "DispatchDesk#pick"
  end

  def test_rejects_leaving_behind_a_call_that_can_reach_the_other_overload
    dispatch("value")
    status, rows, = tydy("refs", "Pouch#parcel_cost")
    assert_equal 1, status, rows.inspect
    assert_equal false, rows.last.dig("result", "complete")
    assert_includes file("lib/dispatch.rb"), "pick(value).parcel_cost"
  end

  def test_a_known_argument_can_choose_between_two_overloads
    dispatch("1")
    status, rows, = tydy("rename", "Carton#parcel_cost", "delivery_price", "--write")
    assert_equal 0, status, rows.inspect
    assert_includes file("lib/dispatch.rb"), "pick(1).parcel_cost"
    assert_includes file("lib/dispatch.rb"), "def delivery_price"
  end

  def test_every_overload_returns_the_same_class
    dispatch("value", other: "Carton")
    status, rows, = tydy("rename", "Carton#parcel_cost", "delivery_price", "--write")
    assert_equal 0, status, rows.inspect
    assert_includes file("lib/dispatch.rb"), "pick(value).delivery_price"
  end

  def test_a_local_can_keep_the_result_of_either_overload
    dispatch("value", receiver: "item = pick(flag ? value : 1)\n    item")
    both_choices
  end

  def test_parentheses_do_not_settle_the_choice
    dispatch("value", receiver: "(pick(value))")
    both_choices
  end

  def test_an_alias_of_a_local_inside_a_block
    dispatch("value", receiver: "item = pick(value); copy = item; 1.times { return copy.parcel_cost }; Carton.new")
    both_choices
  end

  def test_an_unrelated_local_does_not_choose_the_receiver
    dispatch("value", receiver: "item = pick(value); selected = Carton.new; selected")
    status, rows, = tydy("rename", "Carton#parcel_cost", "delivery_price", "--write")
    assert_equal 0, status, rows.inspect
    assert_includes file("lib/dispatch.rb"), "selected.delivery_price"
  end

  %w[send public_send __send__ method].each do |operation|
    define_method("test_an_overloaded_receiver_of_#{operation}") do
      message = "#{operation}(:parcel_cost)"
      message += ".call" if operation == "method"
      dispatch("value", receiver: "item = pick(value); item", message: message)
      before = [file("lib/dispatch.rb"), file("sig/dispatch.rbs")]
      status, rows, = tydy("rename", "Carton#parcel_cost", "delivery_price", "--write")
      assert_equal 1, status, rows.inspect
      assert_equal "refused", rows.last.dig("result", "verdict")
      assert_equal before, [file("lib/dispatch.rb"), file("sig/dispatch.rbs")]
    end
  end

  def test_an_unambiguous_named_call_can_still_be_renamed
    dispatch('"large"', message: "send(:parcel_cost)")
    status, rows, = tydy("rename", "Carton#parcel_cost", "delivery_price", "--write")
    assert_equal 0, status, rows.inspect
    assert_includes file("lib/dispatch.rb"), "send(:delivery_price)"
  end

  def by_keyword(argument, ambiguous: false)
    dispatch("value", receiver: "item = pick(#{argument}); item")
    rb = "lib/dispatch.rb"
    sig = "sig/dispatch.rbs"
    body = ambiguous ? "args.fetch(0).fetch(:id).is_a?(String)" : "!args.empty?"
    File.write(File.join(@copy, rb), file(rb).sub("def pick(value)", "def pick(*args)").sub("value.is_a?(String)", body))
    choices = ambiguous ? "(id: String) -> Carton\n          | (id: Integer) -> Pouch" :
      "() -> Pouch\n          | (id: Integer) -> Carton\n          | (Hash[Symbol, Integer]) -> Carton"
    File.write(File.join(@copy, sig), file(sig).sub(/\(String\) -> Carton\s+\| \(Integer\) -> Pouch/, choices))
  end

  def test_a_keyword_splat_can_be_empty
    by_keyword("**value")
    status, rows, = tydy("rename", "Carton#parcel_cost", "delivery_price", "--write")
    assert_equal 1, status, rows.inspect
    assert_equal "refused", rows.last.dig("result", "verdict")
  end

  def test_a_positional_splat_can_be_empty
    by_keyword("*value")
    status, rows, = tydy("rename", "Carton#parcel_cost", "delivery_price", "--write")
    assert_equal 1, status, rows.inspect
    assert_equal "refused", rows.last.dig("result", "verdict")
  end

  def test_a_keyword_with_unknown_value_can_select_another_result
    by_keyword("id: value", ambiguous: true)
    status, rows, = tydy("rename", "Carton#parcel_cost", "delivery_price", "--write")
    assert_equal 1, status, rows.inspect
    assert_equal "refused", rows.last.dig("result", "verdict")
  end

  def test_an_explicit_keyword_rules_out_the_zero_argument_result
    by_keyword("id: value")
    status, rows, = tydy("rename", "Carton#parcel_cost", "delivery_price", "--write")
    assert_equal 0, status, rows.inspect
    assert_includes file("lib/dispatch.rb"), "item.delivery_price"
  end

  def test_a_keyword_may_still_be_a_positional_hash
    by_keyword("id: value")
    path = "sig/dispatch.rbs"
    File.write(File.join(@copy, path), file(path).sub("(Hash[Symbol, Integer]) -> Carton", "(Hash[Symbol, String]) -> Pouch"))
    ruby = "lib/dispatch.rb"
    File.write(File.join(@copy, ruby), file(ruby).sub("!args.empty?", "!args.empty? && args.first.fetch(:id).is_a?(Integer)"))
    status, rows, = tydy("rename", "Carton#parcel_cost", "delivery_price", "--write")
    assert_equal 1, status, rows.inspect
    assert_equal "refused", rows.last.dig("result", "verdict")
  end

  def by_contents(argument, key:, shape:)
    dispatch(argument)
    read = Array(key).reduce("value") { |part, field| "#{part}.fetch(#{field})" }
    ruby = file("lib/dispatch.rb").sub("value.is_a?", "#{read}.is_a?")
    sig = file("sig/dispatch.rbs").sub("(String)", "(#{shape % "String"})")
      .sub("(Integer)", "(#{shape % "Integer"})")
    File.write(File.join(@copy, "lib/dispatch.rb"), ruby)
    File.write(File.join(@copy, "sig/dispatch.rbs"), sig)
  end

  def test_a_record_type_can_come_from_the_first_overload
    by_contents("{ id: value }", key: ":id", shape: "{ id: %s }")
    both_choices
  end

  def test_a_type_argument_can_be_unknown
    by_contents("[value]", key: "0", shape: "Array[%s]")
    both_choices
  end

  def test_the_value_of_a_nested_record_can_take_its_type_from_the_overload
    by_contents("{ item: { id: value } }", key: %w[:item :id], shape: "{ item: { id: %s } }")
    both_choices
  end

  def test_a_string_key_can_be_missing_from_the_checker_entries
    by_contents('{ "id" => value }', key: '"id"', shape: '{ "id" => %s }')
    both_choices
  end

  def test_the_elements_of_a_tuple_can_be_unknown
    by_contents("[value]", key: "0", shape: "[%s]")
    both_choices
  end

  def test_a_known_record_can_still_select_one_overload
    by_contents("{ id: 1 }", key: ":id", shape: "{ id: %s }")
    status, rows, = tydy("rename", "Pouch#parcel_cost", "delivery_price", "--write")
    assert_equal 0, status, rows.inspect
    assert_includes file("lib/dispatch.rb"), "pick({ id: 1 }).delivery_price"
  end

  private

  def both_choices
    before = [file("lib/dispatch.rb"), file("sig/dispatch.rbs")]
    %w[Carton Pouch].each do |owner|
      status, rows, = tydy("rename", "#{owner}#parcel_cost", "delivery_price", "--write")
      assert_equal 1, status, rows.inspect
      assert_equal before, [file("lib/dispatch.rb"), file("sig/dispatch.rbs")]
      assert_includes kind(rows, "blocker").first.fetch("reason"), "DispatchDesk#pick"
    end
  end
end
