# frozen_string_literal: true

# A nil receiver skips arguments, including calls nested inside them.
require "test_helper"

class LocalSafeNavigationTest < Minitest::Test
  include FixtureProject

  def setup
    @copy = Dir.mktmpdir("tydy")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
    File.write(File.join(@copy, "sig/label.rbs"), <<~RBS)
      class Label
        MISSING: String
        def test: (String? str) -> bool?
        def probe: () -> String
        def wrap: (String text) -> String
        def lookup: (String? str) -> String?
      end
    RBS
  end

  def label(body)
    source = <<~CODE
      class Label
        def test(str)
          #{body}
        end
        def probe
          raise "ran"
        end
        def wrap(text)
          text
        end
        def lookup(str)
          str
        end
      end
    CODE
    File.write(File.join(@copy, "lib/label.rb"), source)
    source
  end

  def refused(source, *args)
    status, lines, = tydy(*args, "--write")
    assert_equal 1, status, lines.inspect
    assert_empty kind(lines, "edit")
    assert_equal source, file("lib/label.rb")
    blocker = kind(lines, "blocker").fetch(0)
    assert_match(/&\. may skip/, blocker["reason"])
    assert blocker["fix"]
  end

  def test_preserve_skipped_arguments_in_both_directions
    ["probe", "probe.upcase", "wrap((probe))", "MISSING"].each do |argument|
      value = argument == "MISSING" ? argument : "probe"
      call = "str&.include?(#{argument})"
      refused(label(call), "extract-local", "lib/label.rb:3", value, "chosen")
      assignment = "chosen = #{value}\n    #{call.sub(value, 'chosen')}"
      refused(label(assignment), "inline-local", "lib/label.rb:3")
    end
  end

  def test_receiver_runs_even_when_it_returns_nil
    source = label('lookup(str)&.include?("Tea")')
    status, lines, = tydy("extract-local", "lib/label.rb:3", "lookup(str)", "chosen", "--write")
    assert_equal 0, status, lines.inspect
    assert_includes file("lib/label.rb"), "chosen = lookup(str)\n    chosen&.include?"
    status, lines, = tydy("inline-local", "lib/label.rb:3", "--write")
    assert_equal 0, status, lines.inspect
    assert_equal source, file("lib/label.rb")
  end
end
