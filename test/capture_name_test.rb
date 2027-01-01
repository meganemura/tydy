# frozen_string_literal: true

# A method lookup can start succeeding after a rename, or lose the
# method it used to capture through a computed name.
require "test_helper"

class CaptureNameTest < Minitest::Test
  include FixtureProject

  def lookup(body, expected: 1, prefix: "")
    FileUtils.rm_rf(@copy) if @copy
    @copy = Dir.mktmpdir("capture")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
    source = <<~RUBY
      class Shelf
        def title = "tea"
        def price = 2
      end
      class Desk
        def read(key)
          #{body}
        rescue NameError
          nil
        end
      end
    RUBY
    source = prefix + source
    sig = <<~RBS
      class Shelf
        def title: () -> String
        def price: () -> Integer
      end
      class Desk
        def read: (Symbol) -> untyped
      end
    RBS
    File.write(File.join(@copy, "lib/desk.rb"), source)
    File.write(File.join(@copy, "sig/desk.rbs"), sig)
    status, rows, = tydy("rename", "Shelf#title", "heading", "--strict", "--write")
    assert_equal expected, status, rows.inspect
    if expected == 1
      assert_equal source, file("lib/desk.rb")
      assert_equal sig, file("sig/desk.rbs")
    end
  end

  def test_computed
    lookup("Shelf.new.method(key).call")
  end

  def test_destination
    lookup("Shelf.new.method(:heading).call")
  end

  def test_unbound_and_public_lookups
    lookup("Shelf.public_instance_method(key).bind_call(Shelf.new)")
    lookup("Shelf.instance_method(:heading).bind_call(Shelf.new)")
    lookup('Shelf.new.public_method("hea\\x64ing").call')
  end

  def test_indirect_and_grouped_lookups
    lookup("Shelf.new.send(:method, key)")
    lookup("Shelf.new.__send__(*[:public_send, :method, :heading])")
    lookup("Shelf.new.method((:title)).call")
    lookup("Shelf.new.method(*[:title]).call")
    lookup("Shelf.new.method(:method).call(key)")
    lookup("Shelf.new.method(:send).call(key)")
  end

  def test_the_method_object_can_reveal_the_old_selector
    lookup("Shelf.new.method(:title).name.to_s")
    lookup('Shelf.new.method("title").original_name')
    lookup("saved = Shelf.new.method(:title); saved.inspect")
    lookup("[Shelf.new.method(:title)]")
    lookup("Shelf.new.method(:title).to_proc.call")
    lookup("Shelf.new.method(:price).name", expected: 0)
  end

  def test_a_refinement_can_observe_the_selector_even_on_immediate_call
    lookup("Shelf.new.method(:title).call", prefix: <<~RUBY)
      module Special
        refine Method do
          def call = name.to_s
        end
      end
      using Special
    RUBY
  end

  def test_direct_old_and_unrelated_literals
    lookup("Shelf.new.method(:title).call", expected: 0)
    assert_includes file("lib/desk.rb"), "method(:heading)"
    lookup("Shelf.new.method(:price).call", expected: 0)
    assert_includes file("lib/desk.rb"), "method(:price)"
  end

  def test_a_missing_send_can_start_succeeding
    lookup("Shelf.new.send(:heading)")
    lookup('Shelf.new.public_send("hea\\x64ing")')
    lookup("Shelf.new.__send__((:heading))")
    lookup("Shelf.new.try(:heading)")
    lookup("Shelf.new.try!(key)")
  end

  def test_a_forwarded_send_can_observe_either_name
    lookup("Shelf.new.__send__(:send, key)")
    lookup("Shelf.new.send(*[:public_send, :heading])")
    lookup("Shelf.new.send(*[:title])")
    lookup("Shelf.new.send(:send, (:title))")
    lookup("Shelf.new.send(:price)", expected: 0)
  end

  def test_probes_observe_the_destination
    lookup("Shelf.new.respond_to?(:heading)")
    lookup("Shelf.public_method_defined?(:heading)")
    lookup("Shelf.protected_method_defined?(:heading)")
    lookup("Shelf.send(:method_defined?, :heading)")
    lookup("Shelf.new.method(:respond_to?).call(key)")
    lookup("Shelf.new.respond_to?(:price, true)", expected: 0)
  end

  def test_dynamic_predicates_can_change_for_either_spelling
    lookup("Shelf.new.respond_to?(key)")
    lookup("Shelf.new.respond_to?(key, false)")
    lookup("Shelf.new&.respond_to?(*[key, true])")
    lookup("Shelf.method_defined?(key)")
    lookup("Shelf.public_method_defined?(key, false)")
    lookup("Shelf.protected_method_defined?(key)")
    lookup("Shelf.private_method_defined?(key)")
    lookup("Shelf.new.respond_to?(:price, key)", expected: 0)
  end
end
