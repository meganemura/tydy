# frozen_string_literal: true

require "test_helper"

class TypeArgumentContextTest < Minitest::Test
  include FixtureProject

  SOURCE = <<~RUBY
    module Lib
      class Kept
        def pick = nil
        def value; pick(); end; end; end # $ tea
  RUBY

  SIGNATURE = <<~RBS
    type tea = Integer
    module Lib
      type tea = String
      type menu = tea
      class Kept
        def pick: [A] () -> nil
        def value: () -> nil
      end
    end
  RBS

  def setup
    @copy = Dir.mktmpdir("tydy-type-argument-context")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
    File.write(File.join(@copy, "lib/items.rb"), SOURCE)
    File.write(File.join(@copy, "sig/items.rbs"), SIGNATURE)
  end

  def test_uses_the_namespace_of_the_call_when_the_comment_follows_end
    status, rows, = tydy("inline-type", "Lib::tea", "--write")

    assert_equal 0, status, rows.inspect
    assert_equal SOURCE.sub("# $ tea", "# $ ::String"), file("lib/items.rb")
    assert_includes file("sig/items.rbs"), "type menu = (::String)"
  end

  def test_refuses_an_explicit_type_argument_after_a_crlf_line_ending
    source = SOURCE.gsub("\n", "\r\n")
    path = File.join(@copy, "lib/items.rb")
    File.binwrite(path, source)

    status, rows, = tydy("inline-type", "Lib::tea", "--write")

    assert_equal 1, status, rows.inspect
    assert_includes kind(rows, "blocker").map { _1["reason"] },
                    "cannot verify explicit type arguments after a CRLF line ending"
    assert_equal source, File.binread(path)
    assert_equal SIGNATURE, File.binread(File.join(@copy, "sig/items.rbs"))
  end

  def test_accepts_a_candidate_with_no_crlf_before_its_type_argument
    source = SOURCE.sub(/\n\z/, "\r\n")
    path = File.join(@copy, "lib/items.rb")
    File.binwrite(path, source)

    status, rows, = tydy("inline-type", "Lib::tea", "--write")

    assert_equal 0, status, rows.inspect
    assert_equal source.sub("# $ tea", "# $ ::String"), File.binread(path)
  end

  def test_resolves_the_owner_of_a_call_through_a_module_alias
    source = <<~RUBY
      module Lib
      end
      Names = Lib
      module Outer
        class Names::Kept
          def pick = nil
          def value
            pick() # $ tea
          end
        end
      end
    RUBY
    signature = SIGNATURE.sub("  class Kept\n", "  class Kept\n    type tea = Symbol\n") +
      "module Names = Lib\nmodule Outer\n  type tea = Float\nend\n"
    File.write(File.join(@copy, "lib/items.rb"), source)
    File.write(File.join(@copy, "sig/items.rbs"), signature)

    status, rows, = tydy("inline-type", "Lib::Kept::tea", "--write")

    assert_equal 0, status, rows.inspect
    assert_equal source.sub("# $ tea", "# $ ::Symbol"), file("lib/items.rb")
    assert_includes file("sig/items.rbs"), "type menu = tea"
  end

  def test_skips_a_comment_without_a_call_selector
    source = <<~RUBY
      module Lib
        class Kept
          def pick = nil
          def value
            nil # $ tea
          end
        end
      end
    RUBY
    File.write(File.join(@copy, "lib/items.rb"), source)

    status, rows, = tydy("inline-type", "Lib::tea", "--write")

    assert_equal 0, status, rows.inspect
    assert_equal source, file("lib/items.rb")
    assert_includes file("sig/items.rbs"), "type menu = (::String)"
  end

  def test_uses_the_root_namespace_with_a_single_root_call
    source = "def sink = nil\nsink() # $ tea\n"
    signature = "type tea = Integer\nclass Object\n  def sink: [A] () -> nil\nend\n"
    File.write(File.join(@copy, "lib/items.rb"), source)
    File.write(File.join(@copy, "sig/items.rbs"), signature)

    status, rows, = tydy("inline-type", "tea", "--write")

    assert_equal 0, status, rows.inspect
    assert_equal source.sub("# $ tea", "# $ ::Integer"), file("lib/items.rb")
  end

  def test_resolves_selector_columns_after_multibyte_source
    source = <<~RUBY
      module Lib
        class Kept
          def pick = nil
          def value; "🍵"; nil; end; end; end; sink() # $ tea
      def sink = nil
    RUBY
    signature = SIGNATURE + "class Object\n  def sink: [A] () -> nil\nend\n"
    File.write(File.join(@copy, "lib/items.rb"), source)
    File.write(File.join(@copy, "sig/items.rbs"), signature)

    status, rows, = tydy("inline-type", "Lib::tea", "--write")

    assert_equal 0, status, rows.inspect
    assert_equal source, file("lib/items.rb")
    assert_includes file("sig/items.rbs"), "type menu = (::String)"
  end

  def test_refuses_a_comment_shared_by_calls_in_different_namespaces
    source = "def sink = nil\n" + SOURCE.sub("end # $ tea", "end; sink() # $ tea")
    signature = SIGNATURE + "class Object\n  def sink: [A] () -> nil\nend\n"
    File.write(File.join(@copy, "lib/items.rb"), source)
    File.write(File.join(@copy, "sig/items.rbs"), signature)

    status, rows, = tydy("inline-type", "Lib::tea", "--write")

    assert_equal 1, status, rows.inspect
    assert_includes kind(rows, "blocker").map { _1.fetch("reason") }, "more than one namespace can bind the explicit type arguments"
    assert_equal source, file("lib/items.rb")
    assert_equal signature, file("sig/items.rbs")
  end

  def test_keeps_a_shared_comment_when_both_namespaces_resolve_the_target
    source = "def sink = nil\n" + SOURCE.sub("end # $ tea", "end; sink() # $ ::Lib::tea")
    signature = SIGNATURE + "class Object\n  def sink: [A] () -> nil\nend\n"
    File.write(File.join(@copy, "lib/items.rb"), source)
    File.write(File.join(@copy, "sig/items.rbs"), signature)

    status, rows, = tydy("inline-type", "Lib::tea", "--write")

    assert_equal 0, status, rows.inspect
    assert_equal source.sub("# $ ::Lib::tea", "# $ ::String"), file("lib/items.rb")
  end

end
