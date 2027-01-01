# frozen_string_literal: true

# The receiver of a predicate inside an inherited method can be a subclass.
require "test_helper"

class ImplicitProbeTest < Minitest::Test
  include FixtureProject

  def check_probe(owner, body, singleton: false, expected: 1)
    FileUtils.rm_rf(@copy) if @copy
    @copy = Dir.mktmpdir("probe")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
    prefix = singleton ? "self." : ""
    source = <<~RUBY
      class Base
      end
      class Shelf < Base
        def title = "tea"
      end
      class LowShelf < Shelf
      end
      class Desk
      end
      class #{owner}
        def #{prefix}read(key)
          #{body}
        end
      end
    RUBY
    sig = <<~RBS
      class Base
      end
      class Shelf < Base
        def title: () -> String
      end
      class LowShelf < Shelf
      end
      class Desk
      end
      class #{owner}
        def #{prefix}read: (Symbol) -> bool
      end
    RBS
    File.write(File.join(@copy, "lib/desk.rb"), source)
    File.write(File.join(@copy, "sig/desk.rbs"), sig)
    status, rows, = tydy("rename", "Shelf#title", "heading", "--write", "--strict")
    assert_equal expected, status, rows.inspect
    if expected == 1
      assert kind(rows, "blocker").any? { _1["reason"].include?("checks a computed") }, rows.inspect
      assert_equal source, file("lib/desk.rb")
      assert_equal sig, file("sig/desk.rbs")
    else
      assert_includes file("lib/desk.rb"), "def heading"
    end
  end

  def test_probe_on_either_side_of_the_hierarchy
    %w[Base Shelf LowShelf].each do |owner|
      check_probe(owner, "respond_to?(key)")
      check_probe(owner, "method_defined?(key)", singleton: true)
    end
  end

  def test_a_block_can_change_self
    check_probe("Desk", "Shelf.new.instance_exec { respond_to?(key) }")
  end

  def test_unrelated_class
    check_probe("Desk", "respond_to?(key)", expected: 0)
    check_probe("Desk", "public_method_defined?(key)", singleton: true, expected: 0)
  end
end
