# frozen_string_literal: true

# A computed constant parent can run code, even if both arguments have type String.
require "test_helper"

class ArgumentConstantPathTest < Minitest::Test
  include FixtureProject

  def setup
    @copy = Dir.mktmpdir("tydy")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
    File.write(File.join(@copy, "sig/ticket.rbs"), <<~RBS)
      class Tea
        NAME: String
        class Box
          NAME: String
        end
      end
      class Ticket
        def left: () -> singleton(Tea)
        def right: () -> singleton(Tea)
        def pair: (String a, String b) -> String
        def run: () -> String
      end
    RBS
  end

  def transform(args, *command)
    before = <<~CODE
      class Tea
        NAME = "Tea"
        class Box
          NAME = "Box"
        end
      end
      class Ticket
        def left = Tea
        def right = Tea
        def pair(a, b)
          a + a
        end
        def run
          pair(#{args})
        end
      end
    CODE
    File.write(File.join(@copy, "lib/ticket.rb"), before)
    signature = file("sig/ticket.rbs")
    status, rows, = tydy(*command, "--write")
    if status == 1
      assert_equal before, file("lib/ticket.rb")
      assert_equal signature, file("sig/ticket.rbs")
      assert kind(rows, "blocker").fetch(0)["fix"]
    end
    [status, rows]
  end

  def test_reorder_does_not_exchange_computed_parents
    status, rows = transform("left::NAME, right::Box::NAME", "reorder", "Ticket#pair", "b,a")
    assert_equal 1, status, rows.inspect
    assert_match(/2 arguments run code/, kind(rows, "blocker").first["reason"])
  end

  def test_drop_does_not_skip_the_parent_of_an_unused_argument
    status, rows = transform("Tea::NAME, right::NAME", "drop", "Ticket#pair", "b")
    assert_equal 1, status, rows.inspect
    assert_match(/argument for b/, kind(rows, "blocker").first["reason"])
  end

  def test_inline_does_not_duplicate_the_computed_parent
    status, rows = transform("left::NAME, Tea::NAME", "inline", "Ticket#pair")
    assert_equal 1, status, rows.inspect
    assert_match(/argument 1/, kind(rows, "blocker").first["reason"])
  end

  def test_one_computation_can_cross_a_literal
    status, rows = transform('left::NAME, "Jam"', "reorder", "Ticket#pair", "b,a")
    assert_equal 0, status, rows.inspect
    assert_includes file("lib/ticket.rb"), 'pair("Jam", left::NAME)'
  end

  def test_a_static_absolute_path_can_still_be_dropped
    status, rows = transform("Tea::NAME, ::Tea::Box::NAME", "drop", "Ticket#pair", "b")
    assert_equal 0, status, rows.inspect
    assert_includes file("lib/ticket.rb"), "pair(Tea::NAME)"
  end
end
