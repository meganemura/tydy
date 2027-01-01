# frozen_string_literal: true

# A method lookup can start succeeding after a rename, or lose the
# method it used to capture through a computed name.
require "test_helper"

class CaptureNameTest < Minitest::Test
  include FixtureProject

  def lookup(body, expected: 1)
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

  def test_direct_old_and_unrelated_literals
    lookup("Shelf.new.method(:title).call", expected: 0)
    assert_includes file("lib/desk.rb"), "method(:heading)"
    lookup("Shelf.new.method(:price).call", expected: 0)
    assert_includes file("lib/desk.rb"), "method(:price)"
  end
end
