# frozen_string_literal: true

require "open3"
require "test_helper"

class ConstantTypeMoveTest < Minitest::Test
  include FixtureProject

  def setup
    @copy = Dir.mktmpdir("constant-type")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
    File.write(File.join(@copy, "lib/events.rb"), <<~RUBY)
      class Jam
        class Exception
        end
      end
      class Tea
        NUM = 3
      end
    RUBY
  end

  def test_moving_preserves_resolved_type_names_and_literal_values
    write_signature('::Integer | ::Exception | "::Tea"')
    original_type = type_of("::Tea::NUM")

    status, lines, = tydy("move-constant", "Tea::NUM", "Jam", "--write")

    assert_equal 0, status, lines.inspect
    assert_equal '::Integer | ::Exception | "::Tea"', original_type.to_s
    assert_equal original_type.to_s, type_of("::Jam::NUM").to_s
  end

  def test_unresolved_type_cannot_gain_a_binding_at_the_destination
    write_signature("Integer | Missing")
    before = file("sig/events.rbs")
    ruby = file("lib/events.rb")

    status, lines, = tydy("move-constant", "Tea::NUM", "Jam", "--write")

    assert_equal 1, status, lines.inspect
    assert_empty kind(lines, "edit")
    assert_includes kind(lines, "blocker").first.fetch("reason"), "unresolved names: Missing"
    assert_equal before, file("sig/events.rbs")
    assert_equal ruby, file("lib/events.rb")
  end

  def test_regeneration_keeps_the_origin_import_after_moving_to_another_file
    File.write(File.join(@copy, "lib/events.rb"), <<~RUBY)
      # rbs_inline: enabled
      # @rbs use Numeric as Integer,
      #   Comparable as String

      class Tea
        NUM = 3 #: Integer
                #   | String
      end
    RUBY
    File.write(File.join(@copy, "lib/jam.rb"), <<~RUBY)
      # rbs_inline: enabled
      # @rbs use Symbol as Integer, Range as String

      class Jam
      end
    RUBY
    regenerate
    original_type = type_of("::Tea::NUM").to_s
    assert_equal "::Numeric | ::Comparable", original_type

    status, lines, = tydy("move-constant", "Tea::NUM", "Jam", "--write")

    assert_equal 0, status, lines.inspect
    assert_includes file("lib/jam.rb"), "NUM = 3 #: ::Numeric | ::Comparable"
    refute_includes file("lib/events.rb"), "#   | String"
    assert_equal original_type, type_of("::Jam::NUM").to_s
    regenerate
    assert_equal original_type, type_of("::Jam::NUM").to_s
  end

  def test_moving_does_not_carry_an_inline_import_to_a_different_file
    before = <<~RUBY
      # rbs_inline: enabled
      class Tea
        # @rbs use Numeric as Integer
        NUM = 3 #: Integer
      end
    RUBY
    File.write(File.join(@copy, "lib/events.rb"), before)
    File.write(File.join(@copy, "lib/jam.rb"), "# rbs_inline: enabled\nclass Jam\nend\n")
    regenerate

    status, lines, = tydy("move-constant", "Tea::NUM", "Jam", "--write")

    assert_equal 1, status, lines.inspect
    assert_empty kind(lines, "edit")
    assert_includes kind(lines, "blocker").first.fetch("reason"), "move an rbs-inline use annotation"
    assert_equal before, file("lib/events.rb")
    assert_equal "::Numeric", type_of("::Tea::NUM").to_s
  end

  private

  def regenerate
    out, status = Open3.capture2e(Gem.ruby, Gem.bin_path("rbs-inline", "rbs-inline"),
      "--output=sig", "lib", chdir: @copy)
    assert status.success?, out
  end

  def write_signature(type)
    File.write(File.join(@copy, "sig/events.rbs"), <<~RBS)
      class Jam
        class Exception
        end
        class Missing
        end
      end
      class Tea
        # Public values returned by the transport
        NUM: #{type}
      end
    RBS
  end

  def type_of(name)
    loader = RBS::EnvironmentLoader.new
    loader.add(path: Pathname(File.join(@copy, "sig")))
    env = RBS::Environment.from_loader(loader).resolve_type_names
    env.constant_decls.fetch(RBS::TypeName.parse(name)).decl.type
  end
end
