# frozen_string_literal: true

require_relative "test_helper"
require "open3"

class PrivatizeSingletonTest < Minitest::Test
  def run_cli(dir, *args)
    out = StringIO.new
    err = StringIO.new
    status = Tydy::CLI.new(out, err).run([*args, "--root", dir, "--checker", ENV.fetch("TYDY_TEST_CHECKER", "steep")])
    [status, out.string.lines.map { JSON.parse(_1) }, err.string]
  end

  def test_private_on_def_self_uses_private_class_method
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, "lib"))
      FileUtils.mkdir_p(File.join(dir, "sig"))
      File.write(File.join(dir, "Steepfile"), <<~RUBY)
        target :lib do
          signature "sig"
          check "lib"
        end
      RUBY
      File.write(File.join(dir, "lib/tray.rb"), <<~RUBY)
        module Tray
          def self.total(n)
            helper(n) + self.helper(n)
          end

          def self.helper(n)
            n + 1
          end
        end
      RUBY
      File.write(File.join(dir, "sig/tray.rbs"), <<~RBS)
        module Tray
          def self.total: (Integer n) -> Integer
          def self.helper: (Integer n) -> Integer
        end
      RBS

      status, lines, err = run_cli(dir, "private", "Tray.helper", "--write")
      assert_equal 0, status, err
      result = lines.reverse.find { _1.key?("result") }.fetch("result")
      assert_equal "written", result["verdict"]
      assert_equal "checked", result["proof"]
      assert_includes File.read(File.join(dir, "lib/tray.rb")), "  private_class_method def self.helper(n)\n"
      assert_includes File.read(File.join(dir, "sig/tray.rbs")), "  private def self.helper: (Integer n) -> Integer\n"

      run_out, run_err, run_status = Open3.capture3(
        RbConfig.ruby, "-I#{File.join(dir, "lib")}", "-rtray", "-e",
        "puts Tray.total(4); begin; Tray.helper(4); rescue NoMethodError => e; puts e.class; end"
      )
      assert_equal 0, run_status.exitstatus, run_err
      assert_equal ["10", "NoMethodError"], run_out.lines.map(&:strip)
    end
  end

  def test_private_on_explicit_const_singleton_def_refuses
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, "lib"))
      FileUtils.mkdir_p(File.join(dir, "sig"))
      File.write(File.join(dir, "Steepfile"), <<~RUBY)
        target :lib do
          signature "sig"
          check "lib"
        end
      RUBY
      File.write(File.join(dir, "lib/tray.rb"), <<~RUBY)
        module Tray
          def self.total(n)
            helper(n)
          end

          def Tray.helper(n)
            n + 1
          end
        end
      RUBY
      File.write(File.join(dir, "sig/tray.rbs"), <<~RBS)
        module Tray
          def self.total: (Integer n) -> Integer
          def self.helper: (Integer n) -> Integer
        end
      RBS

      status, lines, _err = run_cli(dir, "private", "Tray.helper", "--write")
      assert_equal 1, status
      blockers = lines.select { _1.key?("blocker") }.map { _1["blocker"]["reason"] }
      assert_includes blockers, "cannot privatize a singleton def with receiver Tray"
      refute_includes File.read(File.join(dir, "lib/tray.rb")), "private"
    end
  end
end
