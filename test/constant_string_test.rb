# frozen_string_literal: true

# The source and every replacement site must agree on a frozen string's identity.
require "test_helper"

class ConstantStringTest < Minitest::Test
  include FixtureProject

  FROZEN = "# frozen_string_literal: true\n"

  def setup
    @copy = Dir.mktmpdir("tydy")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    write("Steepfile", original("Steepfile"))
  end

  def write(path, text)
    File.write(File.join(@copy, path), text)
  end

  def rejected(*command)
    files = Dir["#{@copy}/{lib,sig}/*"].to_h { [_1, File.binread(_1)] }
    status, lines, = tydy(*command, "--write")
    assert_equal 1, status, lines.inspect
    assert_empty kind(lines, "edit")
    files.each { |path, bytes| assert_equal bytes, File.binread(path) }
    blocker = kind(lines, "blocker").fetch(0)
    assert blocker["fix"]
    blocker
  end

  def test_a_comment_after_the_class_is_too_late
    write("lib/tea.rb", "class Tea\n#{FROZEN}  def title\n    \"Tea\"\n  end\nend\n")
    write("sig/tea.rbs", "class Tea\n  def title: () -> String\nend\n")
    rejected("extract-constant", "lib/tea.rb:4", '"Tea"', "NAME")
  end

  def test_a_mention_in_prose_is_not_a_directive
    write("lib/tea.rb", "# TODO enable frozen_string_literal: true\nclass Tea\n  NAME = \"Tea\"\nend\n")
    write("sig/tea.rbs", "class Tea\n  NAME: String\nend\n")
    rejected("inline-constant", "Tea::NAME")
  end

  def test_conflicting_directives_use_the_effective_setting
    write("lib/tea.rb", "#{FROZEN}# frozen_string_literal: false\nclass Tea\n  def title\n    \"Tea\"\n  end\nend\n")
    write("sig/tea.rbs", "class Tea\n  def title: () -> String\nend\n")
    rejected("extract-constant", "lib/tea.rb:5", '"Tea"', "NAME")
  end

  def two_files(header)
    write("lib/tea.rb", "#{FROZEN}class Tea\n  NAME = \"Tea\"\n  def title = NAME\nend\n")
    write("lib/menu.rb", "#{header}class Menu\n  def title = Tea::NAME + Tea::NAME\nend\n")
    write("sig/tea.rbs", "class Tea\n  NAME: String\n  def title: () -> String\nend\nclass Menu\n  def title: () -> String\nend\n")
  end

  def test_a_single_unfrozen_destination_blocks_every_edit
    two_files("# TODO enable frozen_string_literal: true\n")
    assert_equal "lib/menu.rb", rejected("inline-constant", "Tea::NAME")["path"]
  end

  def test_identical_ascii_bytes_can_have_different_encodings
    two_files("# encoding: binary\n#{FROZEN}")
    assert_equal "lib/menu.rb", rejected("inline-constant", "Tea::NAME")["path"]
  end

  def test_multiple_sites_in_files_with_real_directives
    two_files("#!/usr/bin/env ruby\n#{FROZEN}")
    status, lines, = tydy("inline-constant", "Tea::NAME", "--write")
    assert_equal 0, status, lines.inspect
    assert_includes file("lib/menu.rb"), '"Tea" + "Tea"'
    assert_includes file("lib/tea.rb"), 'def title = "Tea"'
  end

  def test_multibyte_text_and_comments_use_the_same_byte_offsets_as_the_preview
    two_files("#{FROZEN}# café\n")
    write("lib/tea.rb", file("lib/tea.rb").sub('"Tea"', '"Thé"'))
    status, lines, = tydy("inline-constant", "Tea::NAME", "--write")
    assert_equal 0, status, lines.inspect
    assert_includes file("lib/menu.rb"), '# café'
    assert_includes file("lib/menu.rb"), '"Thé" + "Thé"'
    assert_includes file("lib/tea.rb"), 'def title = "Thé"'
  end

  def test_directive_past_line_three_can_still_precede_the_first_token
    write("lib/tea.rb", "#!/usr/bin/env ruby\n# first\n# second\n#{FROZEN}class Tea\n  def title\n    \"Tea\"\n  end\nend\n")
    write("sig/tea.rbs", "class Tea\n  def title: () -> String\nend\n")
    status, lines, = tydy("extract-constant", "lib/tea.rb:7", '"Tea"', "NAME", "--write")
    assert_equal 0, status, lines.inspect
    assert_includes file("lib/tea.rb"), 'NAME = "Tea"'
  end

  def test_removing_the_first_assignment_preserves_the_header
    write("lib/tea.rb", "#{FROZEN}NAME = \"Tea\"\nclass Tea\n  def title = \"Jam\"\nend\n")
    write("lib/menu.rb", "#{FROZEN}class Menu\n  def title = NAME\nend\n")
    write("sig/tea.rbs", "NAME: String\nclass Tea\n  def title: () -> String\nend\nclass Menu\n  def title: () -> String\nend\n")
    status, lines, = tydy("inline-constant", "NAME", "--write")
    assert_equal 0, status, lines.inspect
    assert_equal "#{FROZEN}class Tea\n  def title = \"Jam\"\nend\n", file("lib/tea.rb")
  end
end
