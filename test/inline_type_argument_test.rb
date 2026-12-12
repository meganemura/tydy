# frozen_string_literal: true

require "test_helper"

class InlineTypeArgumentTest < Minitest::Test
  include FixtureProject

  def setup
    @copy = Dir.mktmpdir("tydy-inline-type-argument")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
    File.write(File.join(@copy, "sig/tray.rbs"), <<~RBS)
      class Tray
        def pick: [T] () -> Symbol
        def use: [T] (untyped) -> untyped
        def value: () -> untyped
      end
    RBS
  end

  def test_refuses_to_activate_a_previously_detached_type_argument
    refuse_inline("    saved = pick()\n    saved # $ String")
  end

  def test_refuses_to_move_a_type_argument_away_from_its_selector
    refuse_inline("    saved = \"tea\n\"\n    use(saved) # $ String")
  end

  def test_refuses_to_move_a_value_containing_a_type_argument
    refuse_inline("    saved = (\n      pick() # $ String\n    )\n    saved")
  end

  def test_keeps_a_type_argument_on_the_existing_outer_call
    code = source("    saved = pick()\n    use(saved) # $ String")
    status, rows, = inline(code)

    assert_equal 0, status, rows.inspect
    assert_equal code.sub("    saved = pick()\n    use(saved)", "    use(pick())"), file("lib/tray.rb")
  end

  def test_keeps_an_unattached_comment_when_substituting_a_literal
    code = source("    saved = :tea\n    saved # $ String")
    status, rows, = inline(code)

    assert_equal 0, status, rows.inspect
    assert_equal code.sub("    saved = :tea\n    saved", "    :tea"), file("lib/tray.rb")
  end

  private

  def source(body)
    <<~RUBY
      class Tray
        def pick = :tea
        def use(value) = value
        def value
      #{body}
        end
      end
    RUBY
  end

  def refuse_inline(body)
    code = source(body)
    status, rows, = inline(code)

    assert_equal 1, status, rows.inspect
    assert_equal "inlining could change where explicit type arguments attach", kind(rows, "blocker").fetch(0)["reason"]
    assert_empty kind(rows, "edit")
    assert_equal code, file("lib/tray.rb")
  end

  def inline(code)
    File.write(File.join(@copy, "lib/tray.rb"), code)
    tydy("inline-local", "lib/tray.rb:5", "--write")
  end
end
