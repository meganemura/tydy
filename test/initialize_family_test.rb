# frozen_string_literal: true

# #initialize is not merged across unrelated classes through BasicObject#initialize,
# and rename/parameter commands refuse #initialize with one constructor blocker.
require "test_helper"

class InitializeFamilyTest < Minitest::Test
  include FixtureProject

  def setup
    @copy = Dir.mktmpdir("tydy-init")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
    File.write(File.join(@copy, "lib/models.rb"), <<~RUBY)
      class Parent
        def initialize(a, b)
          @a = a
          @b = b
        end
      end

      class Child < Parent
        def initialize(a, b)
          super
        end
      end

      class Unrelated
        def initialize(x)
          @x = x
        end
      end
    RUBY
    File.write(File.join(@copy, "sig/models.rbs"), <<~RBS)
      class Parent
        def initialize: (Integer a, String b) -> void
      end

      class Child < Parent
        def initialize: (Integer a, String b) -> void
      end

      class Unrelated
        def initialize: (Integer x) -> void
      end
    RBS
  end

  def test_family_keeps_subclass_chain_and_excludes_unrelated_initializers
    calls = Tydy::SteepCalls.check(@copy)
    hierarchy = Tydy::Hierarchy.load(calls, @copy)

    assert_equal ["::Parent#initialize", "::Child#initialize"], hierarchy.family(Tydy::Target.parse("Parent#initialize"))
    assert_equal ["::Unrelated#initialize"], hierarchy.family(Tydy::Target.parse("Unrelated#initialize"))
  end

  def test_rename_and_reorder_refuse_initialize_with_constructor_blocker
    status, rows, _err = tydy("rename", "Unrelated#initialize", "setup")
    assert_equal 1, status
    blockers = kind(rows, "blocker")
    assert blockers.any? { _1["reason"].include?("constructor called through .new") }
    refute blockers.any? { _1["reason"].include?("declared by a library") }
    refute blockers.any? { _1["reason"].include?("Parent#initialize") }

    status, rows, _err = tydy("reorder", "Parent#initialize", "b,a")
    assert_equal 1, status
    blockers = kind(rows, "blocker")
    assert blockers.any? { _1["reason"].include?("constructor called through .new") }
    refute blockers.any? { _1["reason"].include?("Unrelated#initialize") }
    refute blockers.any? { _1["reason"].include?("BasicObject#initialize") }
  end
end
