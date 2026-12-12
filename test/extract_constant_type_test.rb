# frozen_string_literal: true

require "open3"
require "test_helper"

class ExtractConstantTypeTest < Minitest::Test
  include FixtureProject

  def setup
    @copy = Dir.mktmpdir("extract-constant-type")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
    File.write(File.join(@copy, "lib/tea.rb"), <<~RUBY)
      # frozen_string_literal: true
      # rbs_inline: enabled
      class Tea
        class Integer
        end
        class Float
        end
        class Symbol
        end
        class String
        end

        def amount = 3
        def discount = 1.5
        def status = :ready
        def label = "Tea"
      end
    RUBY
  end

  def test_extraction_uses_builtin_types_even_when_they_are_shadowed
    generate
    types = {
      "AMOUNT" => ["amount", "3", "::Integer"],
      "DISCOUNT" => ["discount", "1.5", "::Float"],
      "STATUS" => ["status", ":ready", "::Symbol"],
      "LABEL" => ["label", '"Tea"', "::String"]
    }
    types.each do |name, (method, literal, type)|
      index = file("lib/tea.rb").lines.find_index { _1.include?("def #{method} =") }
      status, lines, = tydy("extract-constant", "lib/tea.rb:#{index + 1}", literal, name, "--write")

      assert_equal 0, status, lines.inspect
      assert_includes file("lib/tea.rb"), "#{name} = #{literal} #: #{type}"
      assert_equal type, constant_type(name)
    end

    generate
    types.each { |name, (_, _, type)| assert_equal type, constant_type(name) }
  end

  private

  def generate
    out, status = Open3.capture2e(Gem.ruby, Gem.bin_path("rbs-inline", "rbs-inline"), "--output=sig", "lib", chdir: @copy)
    assert status.success?, out
  end

  def constant_type(name)
    loader = RBS::EnvironmentLoader.new
    loader.add(path: Pathname(File.join(@copy, "sig")))
    env = RBS::Environment.from_loader(loader).resolve_type_names
    env.constant_decls.fetch(RBS::TypeName.parse("::Tea::#{name}")).decl.type.to_s
  end
end
