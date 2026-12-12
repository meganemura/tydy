# frozen_string_literal: true

# A bare send can be parsed as a local when copied to the caller.
require "test_helper"

class InlineSendTest < Minitest::Test
  include FixtureProject

  def expand(body, local: "name")
    @copy = Dir.mktmpdir("inline")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
    source = <<~CODE
      class Ticket
        def name
          "jam"
        end
        def show(name:)
          name
        end
        def pair(a)
          #{body}
        end
        def sample
          pair("!")
        end
        def run
          #{local} = "tea"
          pair("Thé")
        end
      end
    CODE
    signature = <<~RBS
      class Ticket
        def name: () -> String
        def show: (name: String) -> String
        def pair: (String) -> String
        def sample: () -> String
        def run: () -> String
      end
    RBS
    File.write(File.join(@copy, "lib/ticket.rb"), source)
    File.write(File.join(@copy, "sig/ticket.rbs"), signature)
    status, rows, = tydy("inline", "Ticket#pair", "--write")
    if status == 1
      assert_equal source, file("lib/ticket.rb")
      assert_equal signature, file("sig/ticket.rbs")
      assert_empty kind(rows, "edit")
      assert_equal 16, kind(rows, "blocker").first["line"]
    end
    [status, rows]
  end

  def test_a_later_caller_blocks_all_edits
    status, rows = expand("a + name")
    assert_equal 1, status, rows.inspect
    assert_match(/bare call to name/, kind(rows, "blocker").first["reason"])
  end

  def test_a_send_in_a_chain_shares_the_receivers_offset
    status, rows = expand("name.upcase + a")
    assert_equal 1, status, rows.inspect
    assert_match(/name\(\)/, kind(rows, "blocker").first["fix"])
  end

  def test_implicit_keyword_value_can_be_a_method_call
    status, rows = expand("show(name:) + a")
    assert_equal 1, status, rows.inspect
    assert_match(/name: name\(\)/, kind(rows, "blocker").first["fix"])
  end

  def test_no_collision_after_a_multibyte_argument
    status, rows = expand("a + name", local: "item")
    assert_equal 0, status, rows.inspect
    assert_includes file("lib/ticket.rb"), '("Thé" + name)'
  end

  def test_an_explicit_send_is_not_a_local
    status, rows = expand("name() + self.name + a")
    assert_equal 0, status, rows.inspect
    assert_includes file("lib/ticket.rb"), 'name() + self.name + "Thé"'
  end
end
