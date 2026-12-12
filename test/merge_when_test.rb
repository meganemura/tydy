# frozen_string_literal: true

require_relative "test_helper"

class MergeWhenTest < Minitest::Test
  include FixtureProject

  PATH = "lib/status.rb"
  SIG = "sig/status.rbs"
  ARGS = ["merge-when", "#{PATH}:5"].freeze

  def test_plan_and_merge_without_changing_the_fallback_or_later_calls
    text = split("1.abs")
    prepare(text)
    before = instance
    status, lines, = tydy(*ARGS)
    assert_equal 0, status, lines.inspect
    assert_equal "possible", lines.last.dig("result", "verdict")
    assert_equal [":open"], lines.last.dig("result", "missing")
    assert_equal text, file(PATH)

    status, lines, = tydy(*ARGS, "--write")
    assert_equal 0, status, lines.inspect
    assert_equal "checked", lines.last.dig("result", "proof")
    assert_equal original(PATH).sub("then 1", "then 1.abs"), file(PATH)
    assert_equal original(SIG), file(SIG)
    [before, instance].each do |object|
      assert_equal [1, 1, nil, nil], %i[paid void open other].map { object.price(_1) }
      assert_equal [1, nil, 2], %i[paid void open].map { object.count(_1) }
    end
  end

  def test_multiline_bodies_and_one_evaluation_of_the_subject
    text = <<~RUBY
      class Status
        def price(states, log, fail)
          case take(states)
          when :paid
            log << 1
            charge(fail)
          when :void
            log << 1
            charge(fail)
          when :open then 0
          else nil
          end
        end

        def take(states) = states.pop || :open
        def charge(fail) = fail ? raise("fee") : 1
      end
    RUBY
    sig = <<~RBS
      class Status
        type state = :paid | :void | :open
        def price: (Array[state], Array[Integer], bool) -> Integer?
        def take: (Array[state]) -> state
        def charge: (bool) -> Integer
      end
    RBS
    prepare(text, sig)
    before = instance
    status, lines, = tydy("merge-when", "#{PATH}:3", "--write")
    assert_equal 0, status, lines.inspect
    assert_equal [], lines.last.dig("result", "missing")
    assert_includes file(PATH), "when :paid, :void\n      log << 1"
    assert_equal 1, file(PATH).scan("log << 1").size
    [before, instance].each do |object|
      log = []
      states = [:open, :paid, :void]
      assert_equal 1, object.price(states, log, false)
      assert_equal [:open, :paid], states
      assert_raises(RuntimeError) { object.price(states, log, true) }
      assert_equal [:open], states
      assert_equal 0, object.price(states, log, true)
      assert_equal [1, 1], log
    end
  end

  def test_different_calls_after_narrowing
    text = split("lookup(status).amount")
    sig = original(SIG).sub("  def price:", "  def lookup: (:paid) -> First\n            | (:void) -> Second\n  def price:")
    %w[First Second].each do |name|
      sig += "\nclass #{name}\n  def amount: () -> Integer\nend\n"
    end
    lines = refused(text, sig)
    assert_includes kind(lines, "blocker").first["reason"], "typed calls"
  end

  def test_merged_argument_selects_a_wider_overload_and_restores_the_file
    text = split("convert(status)").sub("  def count", "  def convert(status) = 1\n\n  def count")
    sig = original(SIG).sub("  def count:", "  def convert: (:paid) -> Integer\n             | (:void) -> Integer\n             | (:paid | :void) -> Object\n  def count:")
    prepare(text, sig)
    status, lines, = tydy(*ARGS, "--write")
    assert_equal 3, status, lines.inspect
    assert kind(lines, "difference").any? { _1["key"].include?("convert") }
    assert kind(lines, "difference").any? { _1["key"].include?("MethodBodyTypeMismatch") }
    assert_equal text, file(PATH)
    assert_equal sig, file(SIG)
  end

  def test_broad_symbol_duplicate_and_nonadjacent
    refused(split, original(SIG).sub("(state)", "(Symbol)"))
    refused(split.sub("when :void", "when :paid"))
    refused(split.sub("when :void", "when :open then 2\n    when :void"))
  end

  def test_comments_bindings_and_control_flow
    refused(split.sub("when :void", "# still void\n    when :void"))
    refused(split("value = 1"))
    refused(split("__LINE__"))
    refused(split("return 1"))
    refused(split("1 if status == :paid"))
  end

  def test_untyped_call_and_a_later_line_number
    refused(split("unknown(status)"))
    refused(split.sub("else nil", "else __LINE__"))
  end

  def test_cannot_reuse_calls_json
    status, _, err = tydy(*ARGS, "--calls", "calls.json")
    assert_equal 2, status
    assert_includes err, "needs Steep"
  end

  private

  def split(body = "1")
    original(PATH).sub("when :paid, :void then 1", "when :paid then #{body}\n    when :void then #{body}")
  end

  def prepare(text, sig = original(SIG))
    tydy()
    File.write(File.join(@copy, PATH), text)
    File.write(File.join(@copy, SIG), sig)
  end

  def instance
    scope = Module.new
    scope.module_eval(file(PATH))
    scope.const_get(:Status).new
  end

  def refused(text, sig = original(SIG))
    prepare(text, sig)
    status, lines, = tydy(*ARGS, "--write")
    assert_equal 1, status, lines.inspect
    refute_empty kind(lines, "blocker")
    assert_equal text, file(PATH)
    assert_equal sig, file(SIG)
    lines
  end
end
