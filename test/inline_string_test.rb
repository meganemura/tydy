# frozen_string_literal: true

# A method's literals must keep their meaning in every calling file.
require "test_helper"

class InlineStringTest < Minitest::Test
  include FixtureProject

  def setup
    @copy = Dir.mktmpdir("inline")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    write("Steepfile", original("Steepfile"))
  end

  def write(path, text)
    File.write(File.join(@copy, path), text)
  end

  def prepare(frozen:, header:, body: '"Tea"', argument: '"Tea"')
    write("lib/tea.rb", <<~CODE)
      # frozen_string_literal: #{frozen}
      class Tea
        def title(name)
          #{body}
        end
        def sample
          title(#{argument})
        end
      end
    CODE
    write("lib/ticket.rb", <<~CODE)
      #{header}
      class Ticket
        def run(tea)
          tea.title(#{argument}) + tea.title(#{argument})
        end
      end
    CODE
    write("sig/tea.rbs", <<~RBS)
      class Tea
        def title: (String) -> String
        def sample: () -> String
      end
      class Ticket
        def run: (Tea) -> String
      end
    RBS
  end

  def refused
    files = Dir["#{@copy}/{lib,sig}/*"].to_h { [_1, File.binread(_1)] }
    status, rows, = tydy("inline", "Tea#title", "--write")
    assert_equal 1, status, rows.inspect
    assert_empty kind(rows, "edit")
    files.each { |path, bytes| assert_equal bytes, File.binread(path) }
    blocker = kind(rows, "blocker").first
    assert blocker["fix"]
    blocker
  end

  def test_a_single_incompatible_caller_blocks_all_edits
    prepare(frozen: false, header: "# frozen_string_literal: true")
    assert_equal "lib/ticket.rb", refused["path"]
  end

  def test_frozen_string_must_stay_frozen
    prepare(frozen: true, header: "# frozen_string_literal: false")
    assert_equal "lib/ticket.rb", refused["path"]
  end

  def test_encoding_is_visible_even_for_ascii
    prepare(frozen: false, header: "# encoding: binary\n# frozen_string_literal: false")
    assert_equal "lib/ticket.rb", refused["path"]
  end

  def test_matching_files_with_multibyte_body_and_argument
    prepare(frozen: true, header: "# frozen_string_literal: true\n# café", body: '"紅茶" + name', argument: '"Thé"')
    status, rows, = tydy("inline", "Tea#title", "--write")
    assert_equal 0, status, rows.inspect
    assert_equal 3, kind(rows, "result").first["calls"]
    assert_includes file("lib/tea.rb"), '("紅茶" + "Thé")'
    assert_includes file("lib/ticket.rb"), '("紅茶" + "Thé") + ("紅茶" + "Thé")'
  end

  def test_parameter_uses_the_callers_own_directive
    prepare(frozen: true, header: "# frozen_string_literal: false", body: "name")
    status, rows, = tydy("inline", "Tea#title", "--write")
    assert_equal 0, status, rows.inspect
    assert_includes file("lib/ticket.rb"), '"Tea" + "Tea"'
  end

  def test_top_level_definition_leaves_file_directives_intact
    write("lib/tea.rb", "# frozen_string_literal: true\ndef tea\n  \"Tea\"\nend\ndef run\n  tea\nend\n")
    write("sig/tea.rbs", "class Object\n  def tea: () -> String\n  def run: () -> String\nend\n")
    status, rows, = tydy("inline", "Object#tea", "--write")
    assert_equal 0, status, rows.inspect
    assert_equal "# frozen_string_literal: true\ndef run\n  \"Tea\"\nend\n", file("lib/tea.rb")
  end
end
