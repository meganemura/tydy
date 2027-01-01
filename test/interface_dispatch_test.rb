# frozen_string_literal: true

require "test_helper"

class InterfaceDispatchTest < Minitest::Test
  include FixtureProject

  def test_an_included_interface_cannot_rule_out_a_mixin_method
    @copy = Dir.mktmpdir("interface-dispatch")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
    source = <<~RUBY
      module Label
        def title = "tea"
      end
      class Shelf
        include Label
      end
      class Desk
        def read(items)
          items.map(&:title)
        end
      end
    RUBY
    signature = <<~RBS
      module Label
        def title: () -> String
      end
      interface _Record
        def title: () -> String
      end
      class Shelf
        include Label
        include _Record
      end
      class Desk
        def read: (Array[Shelf]) -> Array[String]
      end
    RBS
    File.write(File.join(@copy, "lib/desk.rb"), source)
    File.write(File.join(@copy, "sig/desk.rbs"), signature)
    status, rows, = tydy("rename", "Label#title", "heading", "--strict", "--write")
    assert_equal 1, status, rows.inspect
    assert_includes kind(rows, "blocker").map { _1["reason"] }, "&:title calls the method by name"
    assert_equal source, file("lib/desk.rb")
    assert_equal signature, file("sig/desk.rbs")
  end
end
