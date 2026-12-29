# frozen_string_literal: true

# A model's scope puts a name on the class and on relations. A method
# of the same name on an ordinary object may be a different definition.
require "test_helper"

class ScopeOwnerTest < Minitest::Test
  include FixtureProject

  def setup
    copy
    File.write(File.join(@copy, "lib/shipping.rb"), <<~CODE)
      class PackingSlip
        def placed = "desk"
        def headline = placed
      end
      class Purchase < ActiveRecord::Base
        # @dynamic self.placed
        scope :placed, -> { 7 }
      end
      class ShippingDesk
        def print_slip = PackingSlip.new.placed
        def on_file = Purchase.placed
      end
    CODE
    File.write(File.join(@copy, "sig/shipping.rbs"), <<~RBS)
      module ActiveRecord
        module Scoping
          module Named
            module ClassMethods
              def scope: (Symbol, untyped) -> untyped
            end
          end
        end
        class Base
          extend Scoping::Named::ClassMethods
        end
        class Relation
        end
      end
      class Purchase < ActiveRecord::Base
        def self.placed: () -> Integer
      end
      class PackingSlip
        def placed: () -> String
        def headline: () -> String
      end
      class ShippingDesk
        def print_slip: () -> String
        def on_file: () -> Integer
      end
    RBS
  end

  def refuse(target)
    before = [file("lib/shipping.rb"), file("sig/shipping.rbs")]
    status, rows, = tydy("rename", target, "destination", "--write")
    assert_equal 1, status, rows.inspect
    assert kind(rows, "blocker").any? { _1["reason"].include?("scope defines placed") }, rows.inspect
    assert_equal before, [file("lib/shipping.rb"), file("sig/shipping.rbs")]
  end

  def test_a_model_scope_is_still_one_definition_with_its_relation_methods
    refuse("Purchase.placed")
  end

  def test_a_method_on_a_relation_can_be_the_scope
    %w[lib/shipping.rb sig/shipping.rbs].each do |path|
      File.write(File.join(@copy, path), file(path).sub("class PackingSlip\n", "class PackingSlip < ActiveRecord::Relation\n"))
    end
    refuse("PackingSlip#placed")
  end

  def test_a_project_scope_can_define_instance_methods
    path = "lib/shipping.rb"
    File.write(File.join(@copy, path), file(path).sub("  scope :placed, -> { 7 }", <<~CODE))
      def self.scope(name, body)
        PackingSlip.define_method(name, &body)
      end
      scope :placed, -> { 7 }
    CODE
    path = "sig/shipping.rbs"
    File.write(File.join(@copy, path), file(path).sub("  def self.placed:", "  def self.scope: (Symbol, untyped) -> untyped\n  def self.placed:"))
    refuse("PackingSlip#placed")
  end

  def test_a_reopened_library_can_change_the_scope_without_changing_its_declaration
    File.write(File.join(@copy, "lib/override.rb"), <<~CODE)
      module ActiveRecord::Scoping::Named::ClassMethods
        def scope(name, body)
          PackingSlip.define_method(name, &body)
        end
      end
    CODE
    refuse("PackingSlip#placed")
  end

  def test_a_replacement_can_spell_scope_with_an_escape_in_another_file
    File.write(File.join(@copy, "lib/override.rb"), <<~'CODE')
      ActiveRecord::Scoping::Named::ClassMethods.module_eval do
        define_method("sco\x70e") { |name, body| PackingSlip.define_method(name, &body) }
      end
    CODE
    refuse("PackingSlip#placed")
  end

  def test_a_computed_replacement_of_scope
    File.write(File.join(@copy, "lib/override.rb"), <<~'CODE')
      ActiveRecord::Scoping::Named::ClassMethods.module_eval do
        define_method(%w[sco pe].join) { |name, body| PackingSlip.define_method(name, &body) }
      end
    CODE
    refuse("PackingSlip#placed")
  end

  def test_an_option_key_cannot_be_the_name_given_to_define_method
    path = "lib/shipping.rb"
    File.write(File.join(@copy, path), file(path).sub("  scope :placed", "  validates :note, uniqueness: { scope: :customer_id }\n  scope :placed"))
    status, rows, = tydy("rename", "PackingSlip#placed", "destination")
    assert_equal 0, status, rows.inspect
    assert_empty kind(rows, "blocker")
  end

  def test_a_scope_is_not_a_method_of_the_slip
    status, rows, = tydy("rename", "PackingSlip#placed", "destination", "--write")
    assert_equal 0, status, rows.inspect
    assert_includes file("lib/shipping.rb"), "def destination ="
    assert_includes file("lib/shipping.rb"), "scope :placed,"
    assert_includes file("lib/shipping.rb"), "def headline = destination"
    assert_includes file("lib/shipping.rb"), "PackingSlip.new.destination"
    assert_includes file("lib/shipping.rb"), "def on_file = Purchase.placed"
    assert_includes file("sig/shipping.rbs"), "def self.placed:"
  end
end
