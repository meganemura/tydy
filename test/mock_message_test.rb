# frozen_string_literal: true

require "test_helper"

class MockMessageTest < Minitest::Test
  include FixtureProject

  SOURCE = <<~RUBY
    class PackingSlip
      def placed = "desk"
    end
    class Counter
      include RSpec::Mocks::ExampleMethods
      def print_slip(slip)
        allow(slip).to receive(:placed).and_return("front")
        slip.placed
      end
      def all_slips
        allow_any_instance_of(PackingSlip).to receive(:placed).and_return("back")
        PackingSlip.new.placed
      end
    end
  RUBY
  TYPES = <<~RBS
    module RSpec
      module Mocks
        class AllowanceTarget
          def to: (untyped) -> untyped
        end
        class AnyInstanceAllowanceTarget
          def to: (untyped) -> untyped
        end
        module Matchers
          class Receive
            def and_return: (*untyped) -> untyped
          end
        end
        module ExampleMethods
          def allow: (untyped) ?{ (?) -> untyped } -> ::RSpec::Mocks::AllowanceTarget
          def allow_any_instance_of: (untyped) ?{ (?) -> untyped } -> ::RSpec::Mocks::AnyInstanceAllowanceTarget
          def receive: (untyped) ?{ (?) -> untyped } -> ::RSpec::Mocks::Matchers::Receive
        end
      end
    end
    class PackingSlip
      def placed: () -> String
    end
    class Counter
      include RSpec::Mocks::ExampleMethods
      def print_slip: (PackingSlip) -> String
      def all_slips: () -> String
    end
  RBS

  def run_edit(source: SOURCE, types: TYPES)
    copy
    File.write(File.join(@copy, "lib/slip.rb"), source)
    File.write(File.join(@copy, "sig/slip.rbs"), types)
    tydy("rename", "PackingSlip#placed", "destination", "--write")
  end

  def test_both_typed_subjects
    status, lines, = run_edit
    assert_equal 0, status, lines.inspect
    assert_equal [7, 11], kind(lines, "edit").select { _1["kind"] == "test double" }.map { _1["line"] }
    assert_equal SOURCE.gsub("placed", "destination"), file("lib/slip.rb")
  end

  def test_missing_subject_type
    refused(types: TYPES.sub("(PackingSlip)", "(untyped)"))
  end

  def test_different_subject
    refused(types: TYPES.sub("(PackingSlip)", "(String)"))
  end

  def test_class_object_is_not_an_instance
    refused(source: SOURCE.sub("allow(slip)", "allow(PackingSlip)"))
  end

  def test_different_matcher
    refused(types: TYPES.sub("-> ::RSpec::Mocks::Matchers::Receive", "-> untyped"))
  end

  def test_a_helper_can_change_the_meaning_of_the_stub
    refused(source: SOURCE + "class Counter; def receive(name) = name; end\n")
  end

  def test_a_different_chain_can_pass_the_message_to_another_subject
    refused(source: SOURCE.sub("to receive(:placed)", "to other(receive(:placed))"))
  end

  def test_computed_subject
    refused(source: SOURCE.sub("allow(slip)", "allow(flag ? slip : other)"))
  end

  def test_only_a_direct_construction_can_supply_a_local
    source = SOURCE.sub('print_slip(slip)', "print_slip(slip)\n    slip = PackingSlip.new")
    status, lines, = run_edit(source: source)
    assert_equal 0, status, lines.inspect
    assert_equal source.gsub("placed", "destination"), file("lib/slip.rb")
  end

  def test_a_saved_type_may_describe_only_one_branch
    source = SOURCE.sub('print_slip(slip)', "print_slip(flag, unknown)\n    slip = flag ? PackingSlip.new : unknown")
    refused(source: source, types: TYPES.sub("(PackingSlip)", "(bool, untyped)"))

    # Recreate the saved call that an ordinary join can produce.
    calls = Tydy::SteepCalls.check(@copy)
    allow = calls.named("allow").find { _1.path == "lib/slip.rb" }
    allow.arguments.fetch(0)["type"] = "::PackingSlip"
    snapshot = File.join(@copy, "before.json")
    File.write(snapshot, JSON.generate(calls.json))
    status, lines, = tydy("rename", "PackingSlip#placed", "destination", "--calls", snapshot)
    assert_equal 1, status, lines.inspect
    assert kind(lines, "blocker").any? { _1["line"] == 8 && _1["reason"].include?("receive(:placed)") }
  end

  def test_a_local_from_another_call_stays_unsettled_despite_its_type
    source = SOURCE.sub('print_slip(slip)', "print_slip(slip)\n    slip = choose(slip)")
    types = TYPES.sub("  def print_slip:", "  def choose: (PackingSlip) -> PackingSlip\n  def print_slip:")
    refused(source: source, types: types)
  end

  def refused(source: SOURCE, types: TYPES)
    status, lines, = run_edit(source: source, types: types)
    assert_equal 1, status, lines.inspect
    assert kind(lines, "blocker").any? { _1["reason"].include?("receive(:placed)") }
    assert_equal source, file("lib/slip.rb")
  end
end
