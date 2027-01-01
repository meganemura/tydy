# frozen_string_literal: true

# The receiver of a predicate inside an inherited method can be a subclass.
require "test_helper"

class ImplicitProbeTest < Minitest::Test
  include FixtureProject

  def check_probe(owner, body, singleton: false, expected: 1, parent: nil)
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
      class Desk#{" < #{parent}" if parent}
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

  def test_an_apparently_unrelated_class_can_inherit_through_a_computed_parent
    check_probe("Desk", "respond_to?(key)", parent: 'Object.const_get("Shelf")')
    check_probe("Desk", "public_method_defined?(key)", singleton: true, parent: 'Object.const_get("Shelf")')
  end

  def test_only_a_known_unrelated_name_is_safe
    check_probe("Desk", "respond_to?(key)")
    check_probe("Desk", "public_method_defined?(key)", singleton: true)
    check_probe("Desk", "respond_to?(:price)", expected: 0)
    check_probe("Desk", "public_method_defined?(:price)", singleton: true, expected: 0)
  end

  def test_ruby_can_include_a_module_without_a_signature_edge
    %w[include prepend].product(["Feature", 'Object.const_get("Feature")']).each do |operation, mod|
      FileUtils.rm_rf(@copy) if @copy
      @copy = Dir.mktmpdir("probe")
      %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
      File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
      source = <<~RUBY
        module Feature
          def title = "tea"
        end
        class Desk
          #{operation} #{mod}
          def read(key) = respond_to?(key)
        end
      RUBY
      sig = <<~RBS
        module Feature
          def title: () -> String
        end
        class Desk
          def read: (Symbol) -> bool
        end
      RBS
      File.write(File.join(@copy, "lib/desk.rb"), source)
      File.write(File.join(@copy, "sig/desk.rbs"), sig)
      status, rows, = tydy("rename", "Feature#title", "heading", "--strict", "--write")
      assert_equal 1, status, rows.inspect
      assert kind(rows, "blocker").any? { _1["reason"].include?("checks a computed") }, rows.inspect
      assert_equal source, file("lib/desk.rb")
      assert_equal sig, file("sig/desk.rbs")
    end
  end
end
