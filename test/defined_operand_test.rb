# frozen_string_literal: true

# defined? observes syntax and can skip evaluation of a substituted call.
require "test_helper"

class DefinedOperandTest < Minitest::Test
  include FixtureProject

  def expand(expression, local: false, probe: "defined?(name)")
    @copy = Dir.mktmpdir("defined")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
    body = local ? "name = #{expression}\n    #{probe}" : "pair(#{expression})"
    source = <<~CODE
      # frozen_string_literal: true
      class Ticket
        def value
          "tea"
        end
        def pair(name)
          #{probe}
        end
        def run(label)
          #{body}
        end
      end
    CODE
    signature = <<~RBS
      class Ticket
        def value: () -> String
        def pair: (String) -> String?
        def run: (String) -> String?
      end
    RBS
    File.write(File.join(@copy, "lib/ticket.rb"), source)
    File.write(File.join(@copy, "sig/ticket.rbs"), signature)
    command = local ? ["inline-local", "lib/ticket.rb:10"] : ["inline", "Ticket#pair"]
    status, rows, = tydy(*command, "--write")
    if status == 1
      assert_equal source, file("lib/ticket.rb")
      assert_equal signature, file("sig/ticket.rbs")
      blocker = kind(rows, "blocker").first
      assert_match(/defined\? observes/, blocker["reason"])
      assert blocker["fix"]
    end
    status
  end

  def test_parameter_cannot_become_a_literal
    assert_equal 1, expand('"tea"')
  end

  def test_local_cannot_become_a_literal
    assert_equal 1, expand('"tea"', local: true, probe: "defined? name")
  end

  def test_local_cannot_defer_a_call_under_defined
    assert_equal 1, expand("value", local: true)
  end

  def test_a_parameter_can_still_be_another_local
    assert_equal 0, expand("label")
    assert_includes file("lib/ticket.rb"), "defined?(label)"
  end

  def test_a_local_alias_preserves_the_classification
    assert_equal 0, expand("label", local: true)
    assert_includes file("lib/ticket.rb"), "defined?(label)"
  end

  def test_unrelated_probe_does_not_block_an_inline
    assert_equal 0, expand('"tea"', probe: 'defined?(other) || name')
    assert_includes file("lib/ticket.rb"), 'defined?(other) || "tea"'
  end
end
