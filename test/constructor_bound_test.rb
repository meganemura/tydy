# frozen_string_literal: true

# An alpha-equivalent initializer can produce a different public constructor.
require "test_helper"

class ConstructorBoundTest < Minitest::Test
  include FixtureProject

  PATH = "sig/items.rbs"

  def setup
    @copy = Dir.mktmpdir("tydy-constructor")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
  end

  def prepare(owner: "Pair[A]", method: "initialize", bound: "< A", extra: "", child: "")
    body = "class Pair\n  def #{method}(a, b)\n  end\nend\n"
    File.write(File.join(@copy, "lib/items.rb"), body)
    sig = "class #{owner}\n  def #{method}: [A, B #{bound}] (A, B) -> void\n#{extra}end\n#{child}"
    File.write(File.join(@copy, PATH), sig)
    [sig, "#{PATH}:2:#{sig.lines[1].index("[") + 2}"]
  end

  def check(changed, **options)
    original, position = prepare(**options)
    status, rows, = tydy("rename-type-param", position, "P", "--write")
    if changed
      assert_equal 1, status, rows.inspect
      assert_includes kind(rows, "blocker").first.fetch("reason"), "::#{changed}.new"
      assert_equal original, file(PATH)
    else
      assert_equal 0, status, rows.inspect
      assert_equal original.lines.map.with_index { |s, i| i == 1 ? s.gsub(/\bA\b/, "P") : s }.join, file(PATH)
    end
  end

  def test_direct_bounds_change_but_array_arguments_are_substituted
    ["<", ">"].each do |role|
      check("Pair", bound: "#{role} A")
      check(nil, bound: "#{role} Array[A]")
    end
  end

  def test_inherited_and_aliased_initializers
    ["A", "P"].each { |name| check("Child", owner: "Pair", child: "class Child[#{name}] < Pair\nend\n") }
    check("Pair", method: "setup", extra: "  alias initialize setup\n")
  end

  def test_an_unchanged_constructor_does_not_block_other_methods
    check(nil, method: "setup", extra: "  def initialize: [A, B < A] (A, B) -> void\n")
    check(nil, extra: "  def self.new: [T] (T, T) -> Pair[T]\n")
  end

  def test_a_new_collision_after_planning_is_detected
    _, position = prepare(owner: "Pair", child: "class Child[T] < Pair\nend\n")
    calls = Tydy::SteepCalls.check(@copy)
    plan = Tydy::RenameTypeParam.new(calls, Tydy::Source.new(@copy, calls.ruby_paths), at: position, to: "P")
    assert plan.ok?, plan.blockers.inspect
    plan.write
    assert_empty plan.differences(Tydy::SteepCalls.check(@copy))
    File.write(File.join(@copy, PATH), file(PATH).sub("Child[T]", "Child[P]"))
    assert_includes plan.differences(Tydy::SteepCalls.check(@copy)), ["::Child.new", 1, 0]
  end
end
