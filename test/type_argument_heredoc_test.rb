# frozen_string_literal: true

require "test_helper"

class TypeArgumentHeredocTest < Minitest::Test
  include FixtureProject

  HEREDOC = <<~'RUBY'
    class Banner
      def part = "ready"
      def banner
        <<~TEXT
          #{part() # $ word
            }
        TEXT
      end
    end
  RUBY

  QUOTED = <<~'RUBY'
    class Banner
      def part = "ready"
      def banner
        "#{part() # $ word
          }\n"
      end
    end
  RUBY

  SIGNATURE = <<~RBS
    class Banner
      type word = String
      type result = word
      def part: [A] () -> String
      def banner: () -> String
    end
  RBS

  def setup
    @copy = Dir.mktmpdir("tydy-type-argument-heredoc")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
    File.write(File.join(@copy, "sig/items.rbs"), SIGNATURE)
  end

  def test_leaves_heredoc_interpolation_comment_in_place
    check_inline(HEREDOC, HEREDOC)
  end

  def test_rewrites_an_ordinary_string_interpolation_argument
    check_inline(QUOTED, QUOTED.sub("# $ word", "# $ ::String"))
  end

  def test_leaves_command_heredoc_interpolation_comment_in_place
    source = HEREDOC.sub("<<~TEXT", "<<~`TEXT`")
    check_inline(source, source)
  end

  private

  def check_inline(source, expected)
    File.write(File.join(@copy, "lib/items.rb"), source)
    status, rows, = tydy("inline-type", "Banner::word", "--write")

    assert_equal 0, status, rows.inspect
    assert_equal expected, file("lib/items.rb")
    assert_equal SIGNATURE.sub("  type word = String\n", "").sub("type result = word", "type result = (::String)"),
                 file("sig/items.rbs")
  end
end
