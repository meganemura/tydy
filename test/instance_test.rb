# frozen_string_literal: true

require_relative "test_helper"

class InstanceTest < Minitest::Test
  include FixtureProject

  ARGS = %w[instance Money.price_tag money].freeze
  CODE = "lib/money.rb"
  SIG = "sig/money.rbs"

  def setup
    tydy(fixture: "instance")
  end

  def test_replaces_only_calls_to_the_selected_class_method
    status, lines, = tydy(*ARGS)
    assert_equal 0, status, lines.inspect
    assert_equal "possible", lines.last.dig("result", "verdict")
    assert_includes kind(lines, "assumption").first.fetch("reason"), "all callers"
    assert_equal original(CODE, fixture: "instance"), file(CODE)
    assert_equal original(SIG, fixture: "instance"), file(SIG)
    before = exercise
    status, lines, = tydy(*ARGS, "--write")
    assert_equal 0, status, lines.inspect
    assert_equal "checked", lines.last.dig("result", "proof")
    assert_equal before, exercise
    assert_equal ["42 yen", "tea bag"], before
    assert_includes file(CODE), "def price_tag(unit)\n    self.amount"
    assert_includes file(CODE), "money.price_tag(unit)"
    assert_includes file(CODE), 'Label.price_tag("tea", " bag")'
    assert_includes file(SIG), "def price_tag: (::String unit) -> ::String"
    assert_includes file(SIG), "def self.price_tag: (String, String) -> String"
    scope = load_classes
    refute_respond_to scope.const_get(:Money), :price_tag
    assert_includes scope.const_get(:Money).public_instance_methods(false), :price_tag
  end

  def test_an_empty_class_method_has_no_body_to_walk
    save(CODE, file(CODE).sub("    money.amount.to_s + unit\n", ""))
    save(SIG, file(SIG).sub("String unit) -> String", "String unit) -> nil")
                       .sub("price: (Money, String) -> String", "price: (Money, String) -> nil"))
    assert_nil exercise.first
    status, lines, = tydy(*ARGS, "--write")
    assert_equal 0, status, lines.inspect
    assert_includes file(CODE), "def price_tag(unit)\n  end"
    assert_nil exercise.first
  end

  def test_argument_order_side_effects_and_exceptions
    save(CODE, file(CODE)
      .sub("def self.price_tag(money, unit)", "def self.price_tag(money, unit, suffix)")
      .sub("amount.to_s + unit", "amount.to_s + unit + suffix")
      .sub("Money.price_tag(money, unit)", "Money.price_tag(money, unit.shift.to_s, unit.fetch(0))"))
    save(SIG, file(SIG).sub("Money money, String unit", "Money, String, String").sub("price: (Money, String)", "price: (Money, Array[String])"))
    order = lambda do
      values = [" yen", "!"]
      result = exercise(values)
      assert_raises(IndexError) { exercise([]) }
      [result.first, values]
    end
    before = order.call
    assert_equal ["42 yen!", ["!"]], before
    status, lines, = tydy(*ARGS, "--write")
    assert_equal 0, status, lines.inspect
    assert_equal before, order.call
  end

  def test_a_subclass_can_dispatch_differently
    save(CODE, file(CODE) + "\nclass Coin < Money\n  def price_tag(unit) = unit\nend\n")
    save(SIG, file(SIG) + "\nclass Coin < Money\n  def price_tag: (String) -> String\nend\n")
    refused("hierarchy")
  end

  def test_implicit_kernel_method_is_a_collision_too
    save(CODE, file(CODE).gsub("price_tag", "format"))
    save(SIG, file(SIG).gsub("price_tag", "format"))
    refused("inherited", %w[instance Money.format money])
  end

  def test_an_autoload_can_have_observable_effects
    save("loader.rb", "autoload :Money, 'money'\n")
    refused("autoload")
  end

  def test_an_unknown_first_argument_cannot_be_the_receiver
    save(SIG, file(SIG).sub("price: (Money,", "price: (untyped,"))
    refused("local")
  end

  def test_private_visibility_on_the_instance_side
    save(CODE, file(CODE).sub("  def self.price_tag", "  private\n  def self.price_tag"))
    refused("visibility")
  end

  def test_assignment_of_the_first_parameter
    save(CODE, file(CODE).sub("    money.amount", "    money = Money.new(1)\n    money.amount"))
    refused("assigns")
  end

  def test_self_or_implicit_calls_would_change_receiver
    save(CODE, file(CODE).sub("    money.amount", "    self.to_s\n    money.amount"))
    refused("context")
    save(CODE, file(CODE).sub("    self.to_s", "    to_s"))
    refused("self")
  end

  def test_gems_may_have_external_callers
    save("money.gemspec", "# Library\n")
    refused("publish")
  end

  def test_a_dynamic_constant_expression_cannot_be_discarded
    save(CODE, file(CODE).sub("Money.price_tag(money", "Money.itself.price_tag(money"))
    refused
  end

  def test_recursive_call_would_overlap_a_parameter_read
    save(CODE, file(CODE).sub("money.amount.to_s + unit", "Money.price_tag(money, unit)"))
    refused("calls itself")
  end

  def test_a_block_or_safe_navigation_can_skip_or_change_a_call
    original_code = file(CODE)
    save(CODE, original_code.sub("Money.price_tag(money", "Money&.price_tag(money"))
    refused
    save(CODE, original_code.sub("Money.price_tag(money, unit)", "Money.price_tag(money, unit) { 1 }"))
    refused
  end

  def test_a_nullable_local_is_not_an_instance
    save(SIG, file(SIG).sub("price: (Money,", "price: (Money?,"))
    refused
  end

  def test_the_first_parameter_must_have_the_same_class
    save(SIG, file(SIG).sub("Money money", "Object money"))
    save(CODE, file(CODE).sub("money.amount", "money"))
    refused("signature")
  end

  def test_a_private_class_field_would_become_instance_state
    save(SIG, file(SIG).sub("  @amount:", "  self.@prefix: String\n  @amount:"))
    save(CODE, file(CODE).sub("money.amount.to_s", "@prefix + money.amount.to_s"))
    refused("class state")
  end

  def test_an_unexpected_return_type_puts_ruby_and_rbs_back
    types = Tydy::SteepCalls.new(@copy)
    before = types.calls
    out = StringIO.new
    cli = Tydy::CLI.new(out, StringIO.new)
    status = cli.send(:change, ARGS.drop(1), { root: @copy, write: true }, "instance", ["PARAM"], before) do |rename, source, hierarchy, args|
      plan = Tydy::Instance.new(rename, source, hierarchy, types: types, param: args.first)
      # The alternative signature still parses. It changes the result
      # of every call, and must not survive the check.
      plan.edits.map! { |e| e.why == "signature" ? e.with(text: e.text.sub("-> ::String", "-> untyped")) : e }
      plan
    end
    assert_equal 3, status, out.string
    assert_equal original(CODE, fixture: "instance"), file(CODE)
    assert_equal original(SIG, fixture: "instance"), file(SIG)
  end

  private

  def load_classes
    scope = Module.new
    scope.module_eval(file(CODE))
    scope
  end

  def exercise(value = " yen")
    scope = load_classes
    receipt = scope.const_get(:Receipt).new
    [receipt.price(scope.const_get(:Money).new(42), value), receipt.label]
  end

  def save(path, text)
    File.write(File.join(@copy, path), text)
  end

  def refused(message = nil, args = ARGS)
    before = [file(CODE), file(SIG)]
    status, lines, = tydy(*args, "--write")
    assert_equal 1, status, lines.inspect
    assert kind(lines, "blocker").any? { _1.fetch("reason").include?(message) }, lines.inspect if message
    assert_equal before, [file(CODE), file(SIG)]
  end
end
