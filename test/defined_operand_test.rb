# frozen_string_literal: true

# defined? observes syntax and can skip evaluation of a substituted call.
require "test_helper"

class DefinedOperandTest < Minitest::Test
  include FixtureProject

  def expand(expression, local: false, probe: "defined?(name)")
    body = local ? "name = #{expression}\n    #{probe}" : "pair(#{expression})"
    command = local ? ["inline-local", "lib/ticket.rb:10"] : ["inline", "Ticket#pair"]
    check_edit(body, probe, command)
  end

  def extract(expression, body = "defined?(#{expression})")
    check_edit(body, "name", ["extract-local", "lib/ticket.rb:10", expression, "name"])
  end

  def check_edit(body, probe, command, constant: nil)
    @copy = Dir.mktmpdir("defined")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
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
    if constant
      source = source.sub("class Ticket\n", "class Ticket\n  LABEL = #{constant}\n")
      signature = signature.sub("class Ticket\n", "class Ticket\n  LABEL: String\n")
    end
    File.write(File.join(@copy, "lib/ticket.rb"), source)
    File.write(File.join(@copy, "sig/ticket.rbs"), signature)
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

  def test_extract_cannot_force_a_call
    assert_equal 1, extract("value")
  end

  def test_extract_cannot_reclassify_a_literal
    assert_equal 1, extract('"tea"', 'defined? "tea"')
  end

  def test_extract_checks_nested_operands
    assert_equal 1, extract("value", "defined?(pair(value))")
  end

  def test_extract_preserves_a_local_alias
    assert_equal 0, extract("label")
    assert_includes file("lib/ticket.rb"), "name = label\n    defined?(name)"
  end

  def test_extract_can_move_the_entire_probe
    assert_equal 0, extract("defined?(value)", "return defined?(value)")
    assert_includes file("lib/ticket.rb"), "name = defined?(value)\n    return name"
  end

  def test_extract_outside_a_probe
    assert_equal 0, extract("value", "return value")
    assert_includes file("lib/ticket.rb"), "name = value\n    return name"
  end

  def test_extract_constant_preserves_a_literal_probe
    assert_equal 1, check_edit('defined?("tea")', "name", ["extract-constant", "lib/ticket.rb:10", '"tea"', "LABEL"])
  end

  def test_inline_constant_preserves_a_direct_probe
    assert_equal 1, check_edit("defined?(LABEL)", "name", ["inline-constant", "Ticket::LABEL"], constant: '"tea"')
  end

  def test_inline_constant_cannot_replace_a_qualified_name_even_with_other_reads
    assert_equal 1, check_edit("defined?(Ticket::LABEL) || LABEL", "name", ["inline-constant", "Ticket::LABEL"], constant: '"tea"')
  end

  def test_an_unrelated_probe_does_not_block_extract_constant
    assert_equal 0, check_edit('defined?(value) && "tea"', "name", ["extract-constant", "lib/ticket.rb:10", '"tea"', "LABEL"])
    assert_includes file("lib/ticket.rb"), "defined?(value) && LABEL"
  end

  def test_an_unrelated_probe_does_not_block_inline_constant
    assert_equal 0, check_edit("defined?(value) && Ticket::LABEL", "name", ["inline-constant", "Ticket::LABEL"], constant: '"tea"')
    assert_includes file("lib/ticket.rb"), 'defined?(value) && "tea"'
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
