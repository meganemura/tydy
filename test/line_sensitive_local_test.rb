# frozen_string_literal: true

require "test_helper"

class LineSensitiveLocalTest < Minitest::Test
  include FixtureProject

  def setup
    @copy = Dir.mktmpdir("tydy")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
    File.write(File.join(@copy, "sig/tray.rbs"), <<~RBS)
      class Tray
        def origin: () -> Integer
        def use: (Integer) -> Integer
        def value: () -> Integer
      end
    RBS
  end

  def edit(body, *args)
    path = File.join(@copy, "lib/tray.rb")
    File.write(path, body)
    status, rows, = tydy(*args, "--write")
    [status, rows, File.read(path)]
  end

  def test_refuses_a_later_line_observation_even_when_it_is_not_the_moved_value
    source = <<~CODE
      class Tray
        def use(value) = value
        def value
          use(1)
          __LINE__
        end
      end
    CODE
    status, rows, actual = edit(source, "extract-local", "lib/tray.rb:4", "1", "saved")
    assert_equal 1, status, rows.inspect
    assert_equal "__LINE__ could change when source lines move", kind(rows, "blocker").fetch(0)["reason"]
    assert_equal source, actual
  end

  def test_allows_a_line_observation_before_the_mutated_source
    source = <<~CODE
      class Tray
        def origin = __LINE__
        def use(value) = value
        def value
          use(1)
        end
      end
    CODE
    status, rows, actual = edit(source, "extract-local", "lib/tray.rb:5", "1", "saved")
    assert_equal 0, status, rows.inspect
    assert_equal source.sub("    use(1)", "    saved = 1\n    use(saved)"), actual
  end

  def test_refuses_to_remove_a_line_before_a_line_observation
    source = <<~CODE
      class Tray
        def use(value) = value
        def value
          saved = 1
          use(saved)
          __LINE__
        end
      end
    CODE
    status, rows, actual = edit(source, "inline-local", "lib/tray.rb:4")
    assert_equal 1, status, rows.inspect
    assert_equal "__LINE__ could change when source lines move", kind(rows, "blocker").fetch(0)["reason"]
    assert_equal source, actual
  end

  def test_refuses_a_call_whose_callee_observes_its_source_line
    source = <<~CODE
      class Tray
        def origin = caller_locations(1, 1).first&.lineno || 0
        def use(value) = value
        def value
          use(
            origin()
          )
        end
      end
    CODE
    status, rows, actual = edit(source, "extract-local", "lib/tray.rb:6", "origin()", "saved")
    assert_equal 1, status, rows.inspect
    assert_equal "caller_locations in lib/tray.rb can observe a moved source line", kind(rows, "blocker").fetch(0)["reason"]
    assert_equal source, actual
  end

  def test_finds_a_line_observation_in_a_singleton_class_receiver
    source = <<~CODE
      class Tray
        def use(value) = value
        def value
          use(1)
          class << (observed = [__LINE__])
          end
          observed.first || 0
        end
      end
    CODE
    status, rows, actual = edit(source, "extract-local", "lib/tray.rb:4", "1", "saved")

    assert_equal 1, status, rows.inspect
    assert_equal "__LINE__ could change when source lines move", kind(rows, "blocker").fetch(0)["reason"]
    assert_equal source, actual
  end

  def test_finds_a_stack_observer_in_a_different_file
    File.write(File.join(@copy, "lib/helper.rb"), <<~CODE)
      module Helper
        def self.origin = caller_locations(1, 1).first&.lineno || 0
      end
    CODE
    File.write(File.join(@copy, "sig/helper.rbs"), "module Helper\n  def self.origin: () -> Integer\nend\n")
    source = <<~CODE
      class Tray
        def use(value) = value
        def value
          use(
            Helper.origin
          )
        end
      end
    CODE
    status, rows, actual = edit(source, "extract-local", "lib/tray.rb:5", "Helper.origin", "saved")

    assert_equal 1, status, rows.inspect
    assert_equal "caller_locations in lib/helper.rb can observe a moved source line", kind(rows, "blocker").fetch(0)["reason"]
    assert_equal source, actual
  end

  def test_refuses_a_shifted_method_declaration_observed_after_extraction
    File.open(File.join(@copy, "sig/tray.rbs"), "a") do |signature|
      signature.puts "class Tray\n  def marker: () -> Integer\nend"
    end
    source = <<~CODE
      class Tray
        def use(value) = value
        def value
          use(1)
          method(:marker).source_location&.last || 0
        end
        def marker = 0
      end
    CODE
    status, rows, actual = edit(source, "extract-local", "lib/tray.rb:4", "1", "saved")

    assert_equal 1, status, rows.inspect
    assert_equal "source_location in lib/tray.rb can observe a moved source line", kind(rows, "blocker").fetch(0)["reason"]
    assert_equal source, actual
  end

  def test_refuses_a_shifted_constant_observed_after_inlining
    File.open(File.join(@copy, "sig/tray.rbs"), "a") do |signature|
      signature.puts "class Tray\n  MARKER: Integer\nend"
    end
    source = <<~CODE
      class Tray
        def use(value) = value
        def value
          local = 1
          use(local)
          Tray.const_source_location(:MARKER)&.last || 0
        end
        MARKER = 0
      end
    CODE
    status, rows, actual = edit(source, "inline-local", "lib/tray.rb:4")

    assert_equal 1, status, rows.inspect
    assert_equal "const_source_location in lib/tray.rb can observe a moved source line", kind(rows, "blocker").fetch(0)["reason"]
    assert_equal source, actual
  end
end
