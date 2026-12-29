# frozen_string_literal: true

require "test_helper"

class OverloadedReceiverTest < Minitest::Test
  include FixtureProject

  def dispatch(index, other: "Pouch")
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
          pick(#{index}).parcel_cost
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
end
