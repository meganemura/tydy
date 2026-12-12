# frozen_string_literal: true

# Both argument positions typecheck, so verify that the original key survives.
require "test_helper"

class InlineKeywordTest < Minitest::Test
  include FixtureProject

  def expand(body, local: false, value: "label", type: "String")
    @copy = Dir.mktmpdir("keywords")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
    source = +<<~CODE
      # frozen_string_literal: true
      class Ticket
        def show(data = "jam", name: "none")
          name
        end
    CODE
    source << "  def pair(name)\n    #{body}\n  end\n" unless local
    source << "  def run\n    label = \"Thé\"\n"
    line = source.lines.size + 1
    source << (local ? "    name = #{value}\n    #{body}\n" : "    pair(#{value})\n")
    source << "  end\nend\n"
    signature = "class Ticket\n  def show: (?String, ?name: String) -> String\n"
    signature += "  def pair: (String) -> #{type}\n" unless local
    signature += "  def run: () -> #{type}\nend\n"
    File.write(File.join(@copy, "lib/ticket.rb"), source)
    File.write(File.join(@copy, "sig/ticket.rbs"), signature)
    command = local ? ["inline-local", "lib/ticket.rb:#{line}"] : ["inline", "Ticket#pair"]
    status, rows, = tydy(*command, "--write")
    assert_equal 0, status, rows.inspect
    file("lib/ticket.rb")
  end

  def test_keeps_a_keyword_before_a_substituted_variable
    assert_includes expand("show(name:)"), "show(name: label)"
  end

  def test_keeps_a_keyword_before_a_literal
    assert_includes expand("show(name:)", value: '"Thé"'), 'show(name: "Thé")'
  end

  def test_leaves_an_explicit_key_alone
    assert_includes expand("show(name: name)"), "show(name: label)"
  end

  def test_expands_hash_shorthand
    assert_includes expand("{name:}", type: "Hash[Symbol, String]"), "{name: label}"
  end

  def test_inline_local_expands_every_shorthand_in_byte_order
    result = expand('show(name:) + show(name:)', local: true, value: '"Thé"')
    assert_includes result, 'show(name: "Thé") + show(name: "Thé")'
  end

  def test_inline_local_preserves_hash_key
    assert_includes expand("{name:}", local: true, type: "Hash[Symbol, String]"), "{name: label}"
  end
end
