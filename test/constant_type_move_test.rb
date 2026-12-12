# frozen_string_literal: true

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

  private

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
