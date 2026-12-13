# frozen_string_literal: true

# Binary byte escapes such as "\xFE".b produce invalid UTF-8 from
# Prism::StringNode#unescaped. Matching literals against route or reflection
# patterns must skip invalid-encoding strings instead of raising ArgumentError.
require "test_helper"

class BinaryStringLiteralTest < Minitest::Test
  include FixtureProject

  def setup
    @copy = Dir.mktmpdir("tydy")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
    File.write(File.join(@copy, "lib/badge.rb"), <<~'RUBY')
      class Badge
        def title
          "new"
        end

        def bytes
          "\xFE".b
        end
      end
    RUBY
    File.write(File.join(@copy, "sig/badge.rbs"), <<~RBS)
      class Badge
        def title: () -> String
        def bytes: () -> String
      end
    RBS
  end

  def test_renames_method_when_unrelated_binary_string_escape_exists
    status, rows, err = tydy("rename", "Badge#title", "caption", "--write")
    assert_equal 0, status, "#{err}\n#{rows.inspect}"
    assert_equal %w[written proven], rows.last.fetch("result").values_at("verdict", "proof")
    assert_includes file("lib/badge.rb"), "def caption\n"
    assert_includes file("lib/badge.rb"), '"\xFE".b'

    mod = Module.new
    mod.module_eval(file("lib/badge.rb"), "lib/badge.rb", 1)
    badge = mod::Badge.new
    assert_equal [254], badge.bytes.bytes
    assert_equal "new", badge.caption
  end
end
