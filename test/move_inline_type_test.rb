# frozen_string_literal: true

require "open3"
require "test_helper"

class MoveInlineTypeTest < Minitest::Test
  include FixtureProject

  def setup
    @copy = Dir.mktmpdir("move-inline-type")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
  end

  def test_move_keeps_the_generated_constant_type_after_regeneration
    File.write(File.join(@copy, "lib/items.rb"), <<~RUBY)
      # rbs_inline: enabled
      class Jam
        class Exception
        end
      end
      class Tea
        NUM = 3 #: Integer | Exception
      end
    RUBY
    generate
    original_type = constant_type("::Tea::NUM")
    assert_equal "::Integer | ::Exception", original_type

    status, lines, = tydy("move-constant", "Tea::NUM", "Jam", "--write")

    assert_equal 0, status, lines.inspect
    assert_includes file("lib/items.rb"), "NUM = 3 #: ::Integer | ::Exception"
    assert_equal original_type, constant_type("::Jam::NUM")
    generate
    assert_equal original_type, constant_type("::Jam::NUM")
  end

  def test_a_string_containing_an_annotation_marker_is_not_a_comment
    File.write(File.join(@copy, "lib/items.rb"), <<~RUBY)
      # frozen_string_literal: true
      # rbs_inline: enabled
      class Jam
        class String
        end
      end
      class Tea
        LABEL = "#: label"
      end
    RUBY
    generate

    status, lines, = tydy("move-constant", "Tea::LABEL", "Jam", "--write")

    assert_equal 0, status, lines.inspect
    assert_includes file("lib/items.rb"), 'LABEL = "#: label" #: ::String'
    generate
    assert_equal "::String", constant_type("::Jam::LABEL")
  end

  def test_a_relative_type_using_a_file_import_requires_qualification
    File.write(File.join(@copy, "lib/items.rb"), <<~RUBY)
      # rbs_inline: enabled
      # @rbs use Errors::Failure
      module Errors
        class Failure
        end
      end
      class Jam
      end
      class Tea
        NUM = 3 #: Integer | Failure
      end
    RUBY
    generate
    original_ruby = file("lib/items.rb")
    original_rbs = file("sig/items.rbs")
    assert_equal "::Integer | ::Errors::Failure", constant_type("::Tea::NUM")

    status, lines, = tydy("move-constant", "Tea::NUM", "Jam", "--write")

    assert_equal 1, status, lines.inspect
    assert_empty kind(lines, "edit")
    assert_match(/no verified binding/, kind(lines, "blocker").fetch(0).fetch("reason"))
    assert_equal original_ruby, file("lib/items.rb")
    assert_equal original_rbs, file("sig/items.rbs")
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
    env.constant_decls.fetch(RBS::TypeName.parse(name)).decl.type.to_s
  end
end
