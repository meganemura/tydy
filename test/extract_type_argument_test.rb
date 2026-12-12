# frozen_string_literal: true

require "test_helper"

class ExtractTypeArgumentTest < Minitest::Test
  include FixtureProject

  def setup
    @copy = Dir.mktmpdir("tydy")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
    File.write(File.join(@copy, "sig/tray.rbs"), <<~RBS)
      class Tray
        def pick: [T] () -> Symbol
        def use: [T] (Symbol) -> Symbol
        def value: () -> untyped
      end
    RBS
  end

  def extract(body, text = "pick()", line = 6, ending: "\n")
    source = <<~CODE
      class Tray
        def pick = :tea
        def use(token) = token
        def value
      #{body}
        end
      end
    CODE
    source = source.gsub("\n", ending)
    File.binwrite(File.join(@copy, "lib/tray.rb"), source)
    status, rows, = tydy("extract-local", "lib/tray.rb:#{line}", text, "saved", "--write")
    [status, rows, source]
  end

  def test_carries_the_annotation_with_the_only_moved_selector
    status, rows, source = extract("    use(\n      pick() # $ String\n    )")
    assert_equal 0, status, rows.inspect
    assert_equal %w[written checked], rows.last.fetch("result").values_at("verdict", "proof")
    assert_equal source.sub("    use(\n      pick() # $ String", "    saved = pick() # $ String\n    use(\n      saved"),
                 file("lib/tray.rb")
  end

  def test_round_trips_the_extracted_call_and_argument
    status, rows, source = extract("    use(\n      pick() # $ String\n    )")
    assert_equal 0, status, rows.inspect

    status, rows, = tydy("inline-local", "lib/tray.rb:5", "--write")

    assert_equal 0, status, rows.inspect
    assert_equal %w[written checked], rows.last.fetch("result").values_at("verdict", "proof")
    assert_equal source, File.binread(File.join(@copy, "lib/tray.rb"))
  end

  def test_refuses_to_inline_the_argument_into_a_declaration_factory
    source = <<~RUBY
      class Tray
        def pick = :tea
        def use(token) = token
        def value
          saved = pick() # $ String
          Data.define(
            saved
          )
        end
      end
    RUBY
    File.write(File.join(@copy, "lib/tray.rb"), source)

    status, rows, = tydy("inline-local", "lib/tray.rb:5", "--write")

    assert_equal 1, status, rows.inspect
    assert_equal "cannot preserve the explicit type arguments during inlining", kind(rows, "blocker").fetch(0)["reason"]
    assert_empty kind(rows, "edit")
    assert_equal source, file("lib/tray.rb")
  end

  def test_keeps_crlf_on_both_edited_lines
    status, rows, source = extract("    use(\n      pick() # $ String\n    )", ending: "\r\n")
    assert_equal 0, status, rows.inspect
    assert_equal source.sub("    use(\r\n      pick() # $ String", "    saved = pick() # $ String\r\n    use(\r\n      saved"),
                 file("lib/tray.rb")
  end

  def test_keeps_the_extracted_crlf_source_when_inlining_is_refused
    status, rows, = extract("    use(\n      pick() # $ String\n    )", ending: "\r\n")
    assert_equal 0, status, rows.inspect
    path = File.join(@copy, "lib/tray.rb")
    extracted = File.binread(path)

    status, rows, = tydy("inline-local", "lib/tray.rb:5", "--write")

    assert_equal 1, status, rows.inspect
    assert_equal "cannot verify a moved type argument in a CRLF source file", kind(rows, "blocker").fetch(0)["reason"]
    assert_empty kind(rows, "edit")
    assert_equal extracted, File.binread(path)
  end

  def test_does_not_move_an_annotation_on_the_outer_call
    status, rows, source = extract("    use(:tea) # $ String", ":tea", 5)
    assert_equal 0, status, rows.inspect
    assert_equal source.sub("    use(:tea)", "    saved = :tea\n    use(saved)"), file("lib/tray.rb")
  end

  def test_refuses_an_attachment_it_cannot_preserve
    status, rows, source = extract("    Data.define(\n      pick() # $ String\n    )")
    assert_equal 1, status, rows.inspect
    assert_equal "cannot preserve the explicit type arguments during extraction", kind(rows, "blocker").fetch(0)["reason"]
    assert_empty kind(rows, "edit")
    assert_equal source, file("lib/tray.rb")
  end
end
