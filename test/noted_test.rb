# frozen_string_literal: true

require "test_helper"
require "digest"
require "rbconfig"

# A rename through calls that the checker resolves only with the notes a
# generator of the project's RBS gives it: tydy reads the noted texts'
# calls from the templates folder in place of the plain files' calls.
class NotedTest < Minitest::Test
  include FixtureProject

  WRITER = File.expand_path("support/note_files.rb", __dir__)
  LIB = File.expand_path("../lib", __dir__)

  def setup
    @folder = Dir.mktmpdir("tydy-noted")
  end

  def teardown
    super
    FileUtils.rm_rf(@folder)
  end

  def write_command
    [RbConfig.ruby, "-I", LIB, WRITER, ".", @folder].join(" ")
  end

  def write_noted
    system(RbConfig.ruby, "-I", LIB, WRITER, ".", @folder, chdir: copy("noted"), exception: true)
  end

  def test_without_the_noted_text_the_call_in_the_module_blocks
    status, lines, = tydy("rename", "Host#label", "title", fixture: "noted")

    assert_equal 1, status
    assert_equal [["lib/labelled.rb", 3]], kind(lines, "blocker").map { [_1["path"], _1["line"]] }
  end

  def test_renames_through_the_noted_text_and_checks_the_noted_text_written_after
    write_noted
    status, lines, = tydy("rename", "Host#label", "title", "--templates", @folder, "--write", "--compile", write_command, fixture: "noted")

    assert_equal 0, status, lines.inspect
    assert_equal "written", kind(lines, "result").first["verdict"]
    assert_equal original("lib/labelled.rb", fixture: "noted").sub("label.upcase", "title.upcase"), file("lib/labelled.rb")
    assert_equal original("lib/host.rb", fixture: "noted").sub("def label", "def title"), file("lib/host.rb")
    refute_includes file("lib/labelled.rb"), "@type self"
  end

  # A folder that holds noted texts alone compiled no template, so a
  # template that names the method is read as without a folder.
  def test_a_folder_of_noted_texts_alone_leaves_the_templates_unread
    FileUtils.mkdir_p(File.join(copy("noted"), "app/views/hosts"))
    File.write(File.join(copy("noted"), "app/views/hosts/show.html.erb"), "<%= Host.new.label %>\n")
    write_noted
    status, lines, = tydy("rename", "Host#label", "title", "--templates", @folder, fixture: "noted")

    assert_equal 1, status, lines.inspect
    assert_equal [["app/views/hosts/show.html.erb", 1, "a template names label in its Ruby, and the type checker does not read templates"]],
                 kind(lines, "blocker").map { [_1["path"], _1["line"], _1["reason"]] }
  end

  def test_unresolved_noted_call_explains_which_calls_to_refresh
    copy("noted")
    File.write(File.join(@copy, "notes.json"), file("notes.json").sub("::Host", "::String"))
    write_noted
    status, lines, = tydy("refs", "Host#label", "--templates", @folder, fixture: "noted")
    assert_equal 1, status, lines.inspect
    fix = kind(lines, "blocker").first.fetch("fix")
    assert_includes fix, "Ruby::NoMethod"
    assert_includes fix, "regenerate the --templates folder"
  end

  def test_refs_reads_the_noted_text

    write_noted
    status, lines, = tydy("refs", "Host#label", "--templates", @folder, fixture: "noted")

    assert_equal 0, status, lines.inspect
    assert_includes kind(lines, "reference").map { [_1["path"], _1["line"]] }, ["lib/labelled.rb", 3]
  end

  def test_refuses_a_file_that_changed_after_its_noted_text_was_written
    write_noted
    File.write(File.join(copy("noted"), "lib/labelled.rb"), original("lib/labelled.rb", fixture: "noted") + "\n")
    status, lines, = tydy("rename", "Host#label", "title", "--templates", @folder, fixture: "noted")

    assert_equal 1, status
    assert_includes kind(lines, "blocker").map { [_1["path"], _1["line"], _1["reason"]] },
      ["lib/labelled.rb", 1, "the checker reads this file with notes, and its noted text cannot be used: the file changed after the noted text was written"]
  end

  def test_a_write_over_noted_calls_needs_the_command_that_writes_them_again
    write_noted
    status, lines, = tydy("rename", "Host#label", "title", "--templates", @folder, "--write", fixture: "noted")

    assert_equal 1, status
    assert_equal ["the checker's calls of this file come from its noted text, and no command writes the noted texts after the write"],
      kind(lines, "blocker").map { _1["reason"] }
    assert_equal original("lib/host.rb", fixture: "noted"), file("lib/host.rb")
  end

  def test_a_failed_compile_does_not_compare_noted_calls_with_plain_calls
    write_noted
    status, lines, = tydy("rename", "Host#label", "title", "--templates", @folder, "--write", "--compile", "false", fixture: "noted")

    assert_equal 3, status, lines.inspect
    assert_equal ["false failed after the write:"], kind(lines, "difference").map { _1["key"].strip }
    assert_equal 1, kind(lines, "result").first["differences"]
    assert_equal original("lib/host.rb", fixture: "noted"), file("lib/host.rb")
    assert_equal original("lib/labelled.rb", fixture: "noted"), file("lib/labelled.rb")
  end

  def test_puts_the_files_back_when_the_noted_text_is_stale_after_the_write
    write_noted
    status, lines, = tydy("rename", "Host#label", "title", "--templates", @folder, "--write", "--compile", "true", fixture: "noted")

    assert_equal 3, status, lines.inspect
    assert_equal original("lib/host.rb", fixture: "noted"), file("lib/host.rb")
    assert_equal original("lib/labelled.rb", fixture: "noted"), file("lib/labelled.rb")
  end
end
