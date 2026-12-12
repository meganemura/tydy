# frozen_string_literal: true

require_relative "test_helper"

class SplitFlagTest < Minitest::Test
  include FixtureProject

  CODE = "lib/price.rb"
  SIG = "sig/price.rbs"
  ARGS = %w[split-flag Price#quote 2 express standard].freeze

  def setup
    tydy(fixture: "flags")
  end

  def test_another_file_keeps_the_call_with_a_variable_flag
    path = "lib/order.rb"
    code = <<~RUBY
      class Order
        def rates(price, amount, fast)
          [price.quote(amount, true), price.quote(amount, fast)]
        end
      end
    RUBY
    File.write(File.join(@copy, path), code)
    File.write(File.join(@copy, "sig/order.rbs"), <<~RBS)
      class Order
        def rates: (Price, Integer, bool) -> Array[Integer]
      end
    RBS
    status, lines, = tydy(*ARGS)
    assert_equal 0, status, lines.inspect
    selected = kind(lines, "candidate").select { _1["path"] == path }
    assert_equal [["price.quote(amount, true)", "price.express(amount)"]], selected.map { _1.values_at("from", "to") }
    skipped = kind(lines, "excluded").select { _1["path"] == path }
    assert_equal [[3, 33]], skipped.map { _1.values_at("line", "column") }
    assert_equal code, file(path)
  end

  def test_selects_only_typed_literals_and_keeps_the_original_method
    status, lines, = tydy(*ARGS)
    assert_equal 0, status, lines.inspect
    assert_equal %w[express(amount) standard(amount)], kind(lines, "candidate").map { _1.fetch("to") }
    exclusions = kind(lines, "excluded")
    assert_equal [7, 17, 23], exclusions.map { _1.fetch("line") }
    assert_includes exclusions[0]["reason"], "literal"
    assert_includes exclusions[1]["reason"], "::Label#quote"
    assert_includes exclusions[2]["reason"], "typed"
    result = lines.last.fetch("result")
    assert_equal({ "express" => 1, "standard" => 1 }, result.fetch("counts"))
    assert_equal ["def express: (::Integer) -> ::Integer", "def standard: (::Integer) -> ::Integer"], result.fetch("rbs")
    assert_equal original(CODE, fixture: "flags"), file(CODE)
    assert_equal original(SIG, fixture: "flags"), file(SIG)
    original = Module.new
    original.module_eval(file(CODE))
    changed = Module.new
    changed.module_eval(proposal(lines))
    [true, false].each do |fast|
      assert_equal original::Price.new.rates(8, fast), changed::Price.new.rates(8, fast)
      assert_equal original::Price.new.quote(8, fast), changed::Price.new.quote(8, fast)
    end
    assert_equal "sale", changed::Label.new.sample
  end

  def test_first_position_and_explicit_receiver
    change(CODE, "def quote(amount, express)", "def quote(express, amount)")
    change(CODE, "quote(amount, true)", "self.quote(true, amount)")
    change(CODE, "quote(amount, false)", "quote(false, amount)")
    change(CODE, "quote(amount, fast)", "quote(fast, amount)")
    change(SIG, "Integer, bool", "bool, Integer")
    status, lines, = tydy("split-flag", "Price#quote", "1", "express", "standard")
    assert_equal 0, status, lines.inspect
    assert_equal %w[self.express(amount) standard(amount)], kind(lines, "candidate").map { _1.fetch("to") }
    assert_equal "def express(amount) = self.quote(true, amount)", lines.last.dig("result", "ruby", 0)
  end

  def test_middle_position_preserves_order_count_and_exceptions
    change(CODE, "def quote(amount, express)", "def quote(amount, express, fee)")
    change(CODE, "amount + 5", "amount + fee")
    change(CODE, "rates(amount, fast)", "rates(values)")
    change(CODE, "quote(amount, true), quote(amount, false), quote(amount, fast)",
      "quote(values.shift.to_i, true, values.shift.to_i), quote(values.shift.to_i, false, values.fetch(0))")
    change(SIG, "(Integer, bool) -> Integer", "(Integer, bool, Integer) -> Integer")
    change(SIG, "rates: (Integer, bool)", "rates: (Array[Integer])")
    status, lines, = tydy(*ARGS)
    assert_equal 0, status, lines.inspect
    [file(CODE), proposal(lines)].each do |text|
      scope = Module.new
      scope.module_eval(text)
      values = [8, 5, 3, 1]
      assert_equal [13, 3], scope::Price.new.rates(values)
      assert_equal [1], values
      assert_raises(IndexError) { scope::Price.new.rates(values) }
      assert_empty values
    end
  end

  def test_a_subclass_can_intercept_the_new_entry_point
    suffix = "\nclass Sale < Price\n  def express(amount) = :other\nend\n"
    change(CODE, "class Label", suffix + "class Label")
    scope = Module.new
    scope.module_eval(file(CODE))
    assert_equal 13, scope::Sale.new.quote(8, true)
    assert_equal :other, scope::Sale.new.express(8)
    refused("subclass")
    change(SIG, "class Label", "class Sale < Price\n  def express: (Integer) -> Symbol\nend\nclass Label")
    refused("subclass")
  end

  def test_reopened_owner_or_inherited_name
    refused("answers", %w[split-flag Price#quote 2 to_s standard])
    change(CODE, "class Label", "class Price\nend\nclass Label")
    refused("single Ruby body")
  end

  def test_private_visibility_in_either_language
    change(SIG, "def quote:", "private def quote:")
    refused("public")
    change(SIG, "private def quote:", "def quote:")
    change(CODE, "  def quote", "  protected\n  def quote")
    refused("hidden")
  end

  def test_super_and_dynamic_lookup
    change(CODE, "express ? amount + 5 : amount", "super")
    refused("super")
    change(CODE, "super", "send(:express, amount)")
    refused("dispatch")
  end

  def test_only_an_actual_boolean_parameter_and_both_literal_values
    refused("bool", %w[split-flag Price#quote 1 express standard])
    change(CODE, "quote(amount, false)", "quote(amount, true)")
    refused("both")
  end

  def test_a_forwarder_reaching_a_different_method_loses_the_proposal
    # The second method has exactly the same type, so diagnostics alone
    # cannot tell that the wrapper is calling the wrong declaration.
    change(CODE, "  def rates", "  def other(amount, express) = amount\n  def rates")
    change(SIG, "  def rates", "  def other: (Integer, bool) -> Integer\n  def rates")
    before = [file(CODE), file(SIG)]
    wrong = Class.new(Tydy::SplitFlag) do
      private

      def insert(path, line, column, entries)
        super(path, line, column, entries.map { _1.sub("self.quote", "self.other") })
      end
    end
    plan = wrong.new(@copy, Tydy::Target.parse("Price#quote"), "2", %w[express standard])
    assert_equal "refused", plan.result[:verdict]
    assert_includes plan.records.last.dig(:blocker, :reason), "dispatch"
    refute plan.records.any? { _1.key?(:candidate) }
    assert_equal before, [file(CODE), file(SIG)]
  end

  def test_usage_is_read_only
    assert_equal 2, tydy(*ARGS, "--write").first
    assert_equal 2, tydy(*ARGS, "--calls", "stale").first
    assert_equal 2, tydy("split-flag", "Price#quote", "0", "yes", "no").first
    assert_equal 2, tydy("split-flag", "Price#quote", "2", "yes", "yes").first
    assert_equal 2, tydy("split-flag", "Price#quote", "2", "yes", "bad.name").first
    assert_equal original(CODE, fixture: "flags"), file(CODE)
    assert_equal original(SIG, fixture: "flags"), file(SIG)
  end

  private

  def change(path, from, to)
    File.write(File.join(@copy, path), file(path).sub(from, to))
  end

  def refused(reason, args = ARGS)
    before = [file(CODE), file(SIG)]
    status, lines, = tydy(*args)
    assert_equal 1, status, lines.inspect
    assert_includes kind(lines, "blocker").first.fetch("reason"), reason
    assert_empty kind(lines, "candidate")
    assert_equal before, [file(CODE), file(SIG)]
  end

  def proposal(lines)
    text = file(CODE)
    kind(lines, "candidate").each { |c| text = text.sub(c.fetch("from"), c.fetch("to")) }
    text.sub("class Price\n", "class Price\n#{lines.last.dig('result', 'ruby').join("\n")}\n")
  end
end
