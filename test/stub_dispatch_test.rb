# frozen_string_literal: true

# Test-double calls such as `stubs(:pulse)`, `expects(:pulse)`, `unstub(:pulse)`,
# `stub(:pulse, ...)`, `receive(:pulse)`, and hash forms like `stubs(pulse: 9)`
# name a method by literal and must refuse instead of silently leaving a stale stub.
require "test_helper"

class StubDispatchTest < Minitest::Test
  include FixtureProject

  def setup
    @copy = Dir.mktmpdir("tydy")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
    File.write(File.join(@copy, "lib/sensor.rb"), <<~RUBY)
      class Sensor
        def pulse
          1
        end

        def measure
          pulse
        end
      end
    RUBY
    File.write(File.join(@copy, "lib/probe.rb"), <<~RUBY)
      class Probe
        def self.stubs(name)
          Sensor.define_method(name) { 9 }
        end

        def self.check
          Probe.stubs(:pulse)
          Sensor.new.measure
        end
      end
    RUBY
    File.write(File.join(@copy, "sig/sensor.rbs"), <<~RBS)
      class Sensor
        def pulse: () -> Integer
        def measure: () -> Integer
      end

      class Probe
        def self.stubs: (Symbol name) -> untyped
        def self.check: () -> Integer
      end
    RBS
  end

  def test_refuses_rename_when_stubs_names_target_symbol
    before = file("lib/sensor.rb")
    status, rows, _err = tydy("rename", "Sensor#pulse", "beat", "--write")
    assert_equal 1, status
    assert_equal "refused", rows.last.dig("result", "verdict")
    assert rows.any? { _1.dig("blocker", "reason") == "stubs(:pulse) names the method by a literal" }, rows.inspect
    assert_equal before, file("lib/sensor.rb")
  end

  def test_refuses_rename_when_stubs_names_target_as_keyword_hash_key
    File.write(File.join(@copy, "lib/probe.rb"), <<~RUBY)
      class Probe
        def self.stubs(**map)
          map
        end

        def self.check
          Probe.stubs(pulse: 9)
          Sensor.new.measure
        end
      end
    RUBY
    File.write(File.join(@copy, "sig/sensor.rbs"), <<~RBS)
      class Sensor
        def pulse: () -> Integer
        def measure: () -> Integer
      end

      class Probe
        def self.stubs: (**untyped map) -> untyped
        def self.check: () -> Integer
      end
    RBS

    status, rows, _err = tydy("rename", "Sensor#pulse", "beat")
    assert_equal 1, status
    assert_equal "refused", rows.last.dig("result", "verdict")
    assert rows.any? { _1.dig("blocker", "reason") == "stubs(:pulse) names the method by a literal" }, rows.inspect
  end

  def test_refuses_expects_unstub_and_receive_in_unchecked_test_file
    Dir.mkdir(File.join(@copy, "test"))
    File.write(File.join(@copy, "lib/probe.rb"), "class Probe\n  def self.check; 1; end\nend\n")
    File.write(File.join(@copy, "sig/sensor.rbs"), <<~RBS)
      class Sensor
        def pulse: () -> Integer
        def measure: () -> Integer
      end

      class Probe
        def self.check: () -> Integer
      end
    RBS
    File.write(File.join(@copy, "test/sensor_test.rb"), <<~RUBY)
      Sensor.any_instance.expects(:pulse)
      Sensor.any_instance.unstub(:pulse)
      allow(Sensor.new).to receive(:pulse)
    RUBY

    status, rows, _err = tydy("rename", "Sensor#pulse", "beat")
    assert_equal 1, status
    reasons = rows.filter_map { _1.dig("blocker", "reason") }
    assert_includes reasons, "expects(:pulse) names the method by a literal"
    assert_includes reasons, "unstub(:pulse) names the method by a literal"
    assert_includes reasons, "receive(:pulse) names the method by a literal"
  end

  def test_allows_rename_when_stubs_names_unrelated_symbol
    File.write(File.join(@copy, "lib/probe.rb"), file("lib/probe.rb").sub(":pulse", ":other"))
    status, rows, err = tydy("rename", "Sensor#pulse", "beat", "--write")
    assert_equal 0, status, "#{err}\n#{rows.inspect}"
    assert_equal %w[written proven], rows.last.fetch("result").values_at("verdict", "proof")
    assert_includes file("lib/sensor.rb"), "def beat\n"
  end
end
