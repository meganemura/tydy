# frozen_string_literal: true

# A send whose name is made at run time keeps the rename's assumption only
# when it can reach the method: by its receiver's type, a constant the
# project never opens, or a name whose every value the source spells.
require "test_helper"

class RunTimeNameTest < Minitest::Test
  include FixtureProject

  def test_chained_callers_do_not_hide_a_computed_argument
    source = <<~RUBY
      class Shelf
        def title = "tea"
        def price = 3
      end
      class Desk
        def pick(field)
          Shelf.new.send(field)
          self
        end
        def both(name)
          pick(name).pick(:price)
        end
      end
    RUBY
    sig = <<~RBS
      class Shelf
        def title: () -> String
        def price: () -> Integer
      end
      class Desk
        def pick: (Symbol) -> Desk
        def both: (Symbol) -> Desk
      end
    RBS
    File.write(File.join(@copy, "lib/desk.rb"), source)
    File.write(File.join(@copy, "sig/desk.rbs"), sig)
    assert_equal [7], run_time_lines("Shelf#title", "heading")
    status, rows, = tydy("rename", "Shelf#title", "heading", "--strict", "--write")
    assert_equal 1, status, rows.inspect
    assert_equal source, file("lib/desk.rb")
  end

  def test_strict_checks_each_send_in_a_chain_with_a_shared_start
    source = <<~RUBY
      class Shelf
        def title = "tea"
      end
      class Robot
        def shelf = Shelf.new
      end
      class Desk
        def read(robot, first, second)
          "棚"; robot.send(first).send(second)
          robot.send(first).send(second)
        end
      end
    RUBY
    sig = <<~RBS
      class Shelf
        def title: () -> String
      end
      class Robot
        def shelf: () -> Shelf
      end
      class Desk
        def read: (Robot, Symbol, Symbol) -> untyped
      end
    RBS
    File.write(File.join(@copy, "lib/desk.rb"), source)
    File.write(File.join(@copy, "sig/desk.rbs"), sig)
    assert_equal [9, 10], run_time_lines("Shelf#title", "heading")
    assert_equal [9, 9, 10, 10], run_time_lines("Robot#shelf", "rack")
    status, rows, = tydy("rename", "Shelf#title", "heading", "--strict", "--write")
    assert_equal 1, status, rows.inspect
    assert_equal source, file("lib/desk.rb")
    assert_equal sig, file("sig/desk.rbs")
  end

  def setup
    @copy = Dir.mktmpdir("tydy")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
    File.write(File.join(@copy, "lib/desk.rb"), <<~RUBY)
      class Shelf
        def title = "tea"
        def price = 3
      end

      class Robot
        def ping = "beep"
      end

      class Desk
        def by_receiver(robot, name)
          robot.send(name)
        end

        def by_self(name)
          send(name)
        end

        def by_untyped(thing, name)
          thing.send(name)
        end

        def by_constant(name)
          Math.send(name, 1.0)
        end

        def by_block(shelf)
          %i[price].each { |n| shelf.send(n) }
        end

        def by_hash(shelf)
          { cost: :price }.each { |_label, n| shelf.send(n) }
        end

        def by_interpolation(shelf)
          [:pri].each { |n| shelf.public_send("\#{n}ce") }
        end

        def by_prefix(shelf, part)
          shelf.send("raw_\#{part}")
        end

        def by_local(shelf)
          field = :price
          shelf.send(field)
        end

        def by_parameter(shelf, field)
          shelf.send(field)
        end

        def caller(shelf)
          by_parameter(shelf, :price)
        end
      end
    RUBY
    File.write(File.join(@copy, "sig/desk.rbs"), <<~RBS)
      class Shelf
        def title: () -> String
        def price: () -> Integer
      end

      class Robot
        def ping: () -> String
      end

      class Desk
        def by_receiver: (Robot robot, Symbol name) -> untyped
        def by_self: (Symbol name) -> untyped
        def by_untyped: (untyped thing, Symbol name) -> untyped
        def by_constant: (Symbol name) -> untyped
        def by_block: (Shelf shelf) -> untyped
        def by_hash: (Shelf shelf) -> untyped
        def by_interpolation: (Shelf shelf) -> untyped
        def by_prefix: (Shelf shelf, String part) -> untyped
        def by_local: (Shelf shelf) -> untyped
        def by_parameter: (Shelf shelf, Symbol field) -> untyped
        def caller: (Shelf shelf) -> untyped
      end
    RBS
  end

  def run_time_lines(method, new_name)
    status, lines, err = tydy("rename", method, new_name)
    assert_includes [0, 1], status, err
    kind(lines, "assumption").select { _1["reason"].end_with?("names a method at run time") }.map { _1["line"] }
  end

  def test_a_name_no_value_spells_and_a_receiver_of_another_class_need_no_assumption
    # Only the untyped receiver can still reach Shelf#title.
    assert_equal [20], run_time_lines("Shelf#title", "heading")
  end

  def test_a_name_whose_values_spell_the_method_keeps_the_assumption
    assert_equal [20, 28, 32, 36, 45, 49], run_time_lines("Shelf#price", "cost")
  end

  def test_the_new_name_counts_too
    assert_equal [20, 40], run_time_lines("Shelf#title", "raw_title")
  end

  def test_a_receiver_of_a_class_that_answers_the_method_keeps_it
    assert_includes run_time_lines("Robot#ping", "pong"), 12
  end
end
