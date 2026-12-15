# frozen_string_literal: true

# A typed `try` call whose resolved declaration is an ordinary method in
# checked source (with no dynamic dispatch or `super`) is not ActiveSupport's
# runtime dispatch and should not block unrelated refactorings.
require "test_helper"

class OrdinaryTryTest < Minitest::Test
  include FixtureProject

  def setup
    @copy = Dir.mktmpdir("tydy")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
    File.write(File.join(@copy, "lib/lamp.rb"), <<~RUBY)
      class Lamp
        def self.power(bright: false)
          bright ? 10 : 1
        end
      end

      class Bench
        def try(tag)
          tag.size
        end

        def inspect_power(tag)
          try_size = Bench.new.try(tag)
          Lamp.power + try_size
        end
      end
    RUBY
    File.write(File.join(@copy, "sig/lamp.rbs"), <<~RBS)
      class Lamp
        def self.power: (?bright: bool) -> Integer
      end

      class Bench
        def try: (String tag) -> Integer
        def inspect_power: (String tag) -> Integer
      end
    RBS
  end

  def test_require_keyword_ignores_ordinary_try_on_another_class
    status, rows, err = tydy("require-keyword", "Lamp.power", "bright", "--write")
    assert_equal 0, status, "#{err}\n#{rows.inspect}"
    assert_equal %w[written checked], rows.last.fetch("result").values_at("verdict", "proof")
    assert_includes file("lib/lamp.rb"), "def self.power(bright:)"
    assert_includes file("lib/lamp.rb"), "Lamp.power(bright: false) + try_size"
    assert_includes file("sig/lamp.rbs"), "def self.power: (bright: bool) -> ::Integer"

    mod = Module.new
    mod.module_eval(file("lib/lamp.rb"), "lib/lamp.rb", 1)
    assert_equal 4, mod::Bench.new.inspect_power("abc")
  end

  # A try that dispatches at run time sends to its own receiver. A Bench
  # cannot answer a class method of Lamp, so these do not block.
  def test_try_that_dispatches_on_an_unrelated_receiver_does_not_block
    File.write(File.join(@copy, "lib/lamp.rb"), file("lib/lamp.rb").sub("tag.size", "public_send(tag).to_s.size"))
    status, rows, err = tydy("require-keyword", "Lamp.power", "bright")
    assert_equal 0, status, "#{err}\n#{rows.inspect}"
  end

  def test_try_that_calls_super_on_an_unrelated_receiver_does_not_block
    File.write(File.join(@copy, "lib/lamp.rb"), file("lib/lamp.rb").sub("tag.size", "super(tag)"))
    status, rows, err = tydy("require-keyword", "Lamp.power", "bright")
    assert_equal 0, status, "#{err}\n#{rows.inspect}"
  end

  def test_refuses_when_try_body_dispatches_on_the_owner
    lamp = file("lib/lamp.rb").sub("class Lamp\n", "class Lamp\n  def self.try(tag)\n    public_send(tag).to_s.size\n  end\n\n").sub("Bench.new.try(tag)", "Lamp.try(tag)")
    File.write(File.join(@copy, "lib/lamp.rb"), lamp)
    File.write(File.join(@copy, "sig/lamp.rbs"), file("sig/lamp.rbs").sub("class Lamp\n", "class Lamp\n  def self.try: (String tag) -> Integer\n"))
    status, rows, _err = tydy("require-keyword", "Lamp.power", "bright")
    assert_equal 1, status
    assert_equal "refused", rows.last.dig("result", "verdict")
    assert rows.any? { _1.dig("blocker", "reason").to_s.include?("try names a method at run time") }, rows.inspect
  end
end
