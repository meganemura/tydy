# frozen_string_literal: true

require "test_helper"

class SteepCallsTest < Minitest::Test
  def test_rbs_location_from_a_ruby_type_assertion
    Dir.mktmpdir("tydy") do |root|
      Dir.mkdir(File.join(root, "sig"))
      File.write(File.join(root, "Steepfile"), <<~RUBY)
        target :lib do
          signature "sig"
          check "sample.rb"
        end
      RUBY
      File.write(File.join(root, "sample.rb"), "value = \"a\" # : MissingType\nvalue\n")

      diagnostics = Tydy::SteepCalls.check(root).diagnostics
      path, diagnostic = diagnostics.fetch(0)
      assert_equal "sample.rb", path
      assert_equal "Ruby::RBSError", diagnostic.fetch("code")
      assert_equal({ "line" => 1, "column" => 16 }, diagnostic.fetch("start"))
      assert_includes diagnostic.fetch("message"), "MissingType"
    end
  end
end
