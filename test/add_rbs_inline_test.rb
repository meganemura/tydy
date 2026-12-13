# frozen_string_literal: true

# Adding a keyword parameter to an rbs-inline file without a `#:` method type
# writes `# @rbs name: Type` in Ruby so regenerating RBS preserves the type.
require "open3"
require "test_helper"

class AddRbsInlineTest < Minitest::Test
  include FixtureProject

  def setup
    @copy = Dir.mktmpdir("tydy")
    %w[lib sig sig/generated].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), <<~STEEP)
      target :app do
        check "lib"
        signature "sig"
      end
    STEEP
  end

  def test_adds_rbs_param_comment_and_survives_rbs_inline_regeneration
    File.write(File.join(@copy, "lib/tally.rb"), <<~RUBY)
      # rbs_inline: enabled
      class Tally
        # @rbs amount: Integer
        # @rbs return: Integer
        def double(amount)
          amount * 2
        end
      end
    RUBY
    File.write(File.join(@copy, "sig/generated/tally.rbs"), <<~RBS)
      # Generated from lib/tally.rb with RBS::Inline

      # rbs_inline: enabled
      class Tally
        # @rbs amount: Integer
        # @rbs return: Integer
        def double: (Integer amount) -> Integer
      end
    RBS

    status, rows, = tydy("add", "Tally#double", "trace", "false", "--type", "bool", "--write")
    assert_equal 0, status, rows.inspect
    assert_equal %w[written checked], rows.last.fetch("result").values_at("verdict", "proof")
    assert_includes file("lib/tally.rb"), "  # @rbs amount: Integer\n  # @rbs trace: bool\n  # @rbs return: Integer\n"
    assert_includes file("sig/generated/tally.rbs"), "?trace: bool"

    stdout, stderr, gen = Open3.capture3("bundle", "exec", "rbs-inline", "--output=sig/generated", "lib", chdir: @copy)
    assert gen.success?, "#{stdout}\n#{stderr}"
    regenerated = file("sig/generated/tally.rbs")
    assert_includes regenerated, "?trace: bool"
    refute_includes regenerated, "untyped"
  end

  def test_refuses_when_def_shares_line_in_rbs_inline_file
    source = <<~RUBY
      # rbs_inline: enabled
      class Tally
        def double(amount) = amount * 2; def triple(amount) = amount * 3
      end
    RUBY
    File.write(File.join(@copy, "lib/tally.rb"), source)
    File.write(File.join(@copy, "sig/generated/tally.rbs"), <<~RBS)
      class Tally
        def double: (Integer amount) -> Integer
        def triple: (Integer amount) -> Integer
      end
    RBS

    status, rows, = tydy("add", "Tally#triple", "trace", "false", "--type", "bool", "--write")
    assert_equal 1, status, rows.inspect
    assert_includes kind(rows, "blocker").fetch(0)["reason"], "# @rbs trace: bool"
    assert_equal source, file("lib/tally.rb")
  end
end
