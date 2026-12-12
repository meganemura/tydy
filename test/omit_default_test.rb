# frozen_string_literal: true

require_relative "test_helper"

class OmitDefaultTest < Minitest::Test
  include FixtureProject

  PATH = "lib/pricing.rb"
  SIG = "sig/pricing.rbs"
  ARGS = ["omit-default", "Invoice#payable", "tax"].freeze

  def test_plan_and_write_only_matching_calls
    text = matching.sub("payable(30)", "payable(30, tax: nil)")
    prepare(text)
    status, lines, = tydy(*ARGS)
    assert_equal 0, status, lines.inspect
    assert_includes kind(lines, "assumption").last["reason"], "future changes"
    assert_equal text, file(PATH)
    check_write(text.sub("payable(100, tax: nil)", "payable(100)"))
    assert_equal [100, 220], invoice.amounts
  end

  def test_a_last_keyword_can_leave_a_trailing_comma_after_the_positional_argument
    text = matching.sub("payable(100, tax: nil)", "payable(100, tax: nil,)")
    prepare(text)
    before = invoice.amounts
    check_write(text.sub("payable(100, tax: nil,)", "payable(100,)"))
    assert_equal before, invoice.amounts
  end

  def test_first_middle_last_only_and_bare
    text = <<~RUBY
      class Invoice
        def payable(tax: 0, a: 1, b: 2)
          tax + a + b
        end

        def amounts
          [payable(tax: 0, a: 4), payable(a: 2, tax: 0, b: 5), payable(b: 3, tax: 0),
           payable(tax: 0,), payable(tax: 1), payable(tax: 0x0), payable(tax: payable(tax: 0))]
        end

        def bare
          payable tax: 0
        end
      end
    RUBY
    sig = <<~RBS
      class Invoice
        def payable: (?tax: Integer, ?a: Integer, ?b: Integer) -> Integer
        def amounts: () -> Array[Integer]
        def bare: () -> Integer
      end
    RBS
    prepare(text, sig)
    expected = text.sub("payable(tax: 0, a: 4)", "payable(a: 4)")
      .sub("a: 2, tax: 0, b: 5", "a: 2, b: 5").sub("b: 3, tax: 0", "b: 3")
      .sub("payable(tax: 0,)", "payable()").sub("payable(tax: 0x0)", "payable()")
      .sub("payable(tax: 0)", "payable()").sub("payable tax: 0", "payable()")
    check_write(expected, sig)
    assert_equal [6, 7, 4, 3, 4, 3, 6], invoice.amounts
    assert_equal 3, invoice.bare
  end

  def test_symbol_and_boolean_defaults_are_distinct_from_other_literals
    %w[:yen false true].each do |default|
      text = <<~RUBY
        class Invoice
          def payable(tax: #{default})
            tax
          end

          def amounts
            [payable(tax: #{default}), payable(tax: nil), payable(tax: :usd)]
          end
        end
      RUBY
      sig = <<~RBS
        class Invoice
          def payable: (?tax: Object?) -> Object?
          def amounts: () -> Array[Object?]
        end
      RBS
      prepare(text, sig)
      before = invoice.amounts
      check_write(text.sub("[payable(tax: #{default})", "[payable()"), sig)
      assert_equal before, invoice.amounts
    end
  end

  def test_other_arguments_keep_their_order_and_exceptions
    text = <<~RUBY
      class Invoice
        def payable(yen, tax: 0, fee: 0)
          yen + tax + fee
        end

        def amount(log, fail)
          payable (log << 1).size, tax: 0, fee: (fail ? raise("fee") : (log << 2).size)
        end
      end
    RUBY
    sig = <<~RBS
      class Invoice
        def payable: (Integer, ?tax: Integer, ?fee: Integer) -> Integer
        def amount: (Array[Integer], bool) -> Integer
      end
    RBS
    prepare(text, sig)
    before = invoice
    check_write(text.sub(".size, tax: 0,", ".size,"), sig)
    [before, invoice].each do |instance|
      log = []
      assert_equal 3, instance.amount(log, false)
      assert_equal [1, 2], log
      assert_raises(RuntimeError) { instance.amount(log, true) }
      assert_equal [1, 2, 1], log
    end
  end

  def test_required_nullable_keyword
    refused(matching, original(SIG).sub("?tax:", "tax:"))
    refused(matching.sub("tax: nil)", "tax:)"))
  end

  def test_no_repeated_default
    refused(original(PATH))
  end

  def test_not_a_literal_default
    ['"zero"', 'yen', '1073741824'].each { |value| refused(matching.sub("tax: nil)", "tax: #{value})")) }
  end

  def test_splat_forwarding_duplicate_and_comment
    ["**{ tax: 1 }", "tax: nil, tax: 1", "# tax\n      tax: nil"].each do |argument|
      refused(matching.sub("200, tax: 20", "200, #{argument}"))
    end
    refused(matching.sub("  def amounts", "  def relay(...) = payable(...)\n  def amounts"),
            original(SIG).sub("  def amounts:", "  def relay: (Integer, ?tax: Integer?) -> Integer\n  def amounts:"))
  end

  def test_union_and_reopened_definition
    refused(matching.sub("  def amounts", "  def price(other) = other.payable(10, tax: nil)\n  def amounts"),
            original(SIG).sub("  def amounts:", "  def price: (Invoice | Estimate) -> Integer\n  def amounts:"))
    refused(matching + "\nclass Invoice\n  def payable(yen, tax: 1) = yen + (tax || 0)\nend\n")
  end

  def test_overload
    refused(matching, original(SIG).sub("?tax: Integer?) -> Integer", "?tax: Integer?) -> Integer\n             | (String) -> String"))
  end

  def test_subclass_with_its_own_default_even_when_the_signature_is_inherited
    text = matching + "\nclass Special < Invoice\n  def payable(yen, tax: 1) = yen + (tax || 0)\nend\n"
    ["", "  def payable: (Integer, ?tax: Integer?) -> Integer\n"].each do |decl|
      refused(text, original(SIG) + "\nclass Special < Invoice\n#{decl}end\n")
    end
  end

  def test_inference_change_restores_the_call
    text = matching.gsub("tax: nil", "tax: 0").sub("yen + (tax || 0)", "tax")
    sig = original(SIG).sub("(Integer, ?tax: Integer?) -> Integer", "[T] (Integer, ?tax: T) -> T")
    prepare(text, sig)
    status, lines, = tydy(*ARGS, "--write")
    assert_equal 3, status, lines.inspect
    assert_includes kind(lines, "difference").first["key"], "payable"
    assert_equal text, file(PATH)
    assert_equal sig, file(SIG)
  end

  private

  def matching
    original(PATH).sub("payable(100)", "payable(100, tax: nil)")
  end

  def prepare(text, sig = original(SIG))
    tydy()
    File.write(File.join(@copy, PATH), text)
    File.write(File.join(@copy, SIG), sig)
  end

  def invoice
    scope = Module.new
    scope.module_eval(file(PATH))
    scope.const_get(:Invoice).new
  end

  def check_write(expected, sig = original(SIG))
    status, lines, = tydy(*ARGS, "--write")
    assert_equal 0, status, lines.inspect
    assert_equal "checked", lines.last.dig("result", "proof")
    assert_equal expected, file(PATH)
    assert_equal sig, file(SIG)
  end

  def refused(text, sig = original(SIG))
    prepare(text, sig)
    status, lines, = tydy(*ARGS, "--write")
    assert_equal 1, status, lines.inspect
    refute_empty kind(lines, "blocker")
    assert_equal text, file(PATH)
    assert_equal sig, file(SIG)
  end
end
