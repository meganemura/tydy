# frozen_string_literal: true

require "test_helper"
require "rbconfig"

# A rename through calls that have a type only once nil is taken to raise:
# the call on the value that may be nil, and the one behind it. The folder
# of a generator holds that reading beside the plain one.
class PastNilTest < Minitest::Test
  include FixtureProject

  WRITER = File.expand_path("support/note_files.rb", __dir__)
  LIB = File.expand_path("../lib", __dir__)

  def setup
    @folder = Dir.mktmpdir("tydy-past-nil")
  end

  def teardown
    super
    FileUtils.rm_rf(@folder)
  end

  def write_command = [RbConfig.ruby, "-I", LIB, WRITER, ".", @folder, "--past-nil"].join(" ")

  def write_noted
    system(RbConfig.ruby, "-I", LIB, WRITER, ".", @folder, "--past-nil", chdir: copy("past_nil"), exception: true)
  end

  def add(path, text)
    File.write(File.join(copy("past_nil"), path), text, mode: "a")
  end

  def rename(name, new_name, *args)
    tydy("rename", "Desk##{name}", new_name, "--templates", @folder, *args, fixture: "past_nil")
  end

  def blockers(lines) = kind(lines, "blocker").map { [_1["path"], _1["line"], _1["reason"]] }

  def test_the_call_behind_one_on_nil_blocks_without_the_folder
    status, lines, = tydy("rename", "Desk#label", "title", fixture: "past_nil")
    assert_equal [1, [["lib/sign.rb", 6]]], [status, blockers(lines).map { _1.take(2) }]
  end

  def test_renames_the_call_behind_one_on_nil
    write_noted
    status, lines, = rename("label", "title", "--write", "--compile", write_command)
    assert_equal [0, "written"], [status, kind(lines, "result").first["verdict"]], lines.inspect
    assert_includes file("lib/sign.rb"), "Desk.open.refresh.title"
  end

  def test_renames_the_call_on_nil_itself
    write_noted
    status, lines, = rename("refresh", "reopen", "--write", "--compile", write_command)
    assert_equal [0, "written"], [status, kind(lines, "result").first["verdict"]], lines.inspect
    assert_includes file("lib/sign.rb"), "Desk.open.reopen.label"
  end

  # After the rename, nil would answer where it raised.
  def test_refuses_a_new_name_that_nil_answers
    write_noted
    status, lines, = rename("refresh", "to_a")
    assert_equal 1, status
    assert_includes blockers(lines).map(&:last), "the call runs on (::Desk | nil), and nil answers to_a, so after the rename a nil receiver would not raise"
  end

  def test_refuses_where_code_reads_the_name_in_the_exception
    add("lib/desk.rb", "\nbegin\n  Sign.new.text\nrescue NoMethodError => e\n  puts e.name\nend\n")
    write_noted
    status, lines, = rename("refresh", "reopen")
    assert_equal 1, status
    assert(blockers(lines).any? { |path, line, reason| [path, line] == ["lib/sign.rb", 6] && reason.include?("may observe the name of refresh") }, lines.inspect)
  end

  # nil answers `present?` itself, so nothing stands on a raise there.
  def test_a_name_that_nil_answers_is_read_as_it_is
    add("lib/sign.rb", "\nclass Sign\n  def lit? = !Desk.open.refresh.spare.to_s.empty?\nend\n")
    add("sig/desk.rbs", "\nclass Sign\n  def lit?: () -> bool\nend\n\nclass Desk\n  def spare: () -> Desk?\nend\n")
    add("lib/desk.rb", "\nclass Desk\n  def spare = nil\nend\n")
    write_noted
    status, lines, = rename("spare", "other", "--write", "--compile", write_command)
    assert_equal [0, "written"], [status, kind(lines, "result").first["verdict"]], lines.inspect
  end

  # The folder says nothing of a text that is not a noted one, and one may
  # have changed since. So nil's own answers are asked again.
  def test_refuses_the_calls_behind_where_a_text_gives_nil_the_name
    write_noted
    add("lib/desk.rb", "\nclass NilClass\n  def refresh = Sign.new\nend\n")
    status, lines, = rename("label", "title")
    assert_equal 1, status
    assert(blockers(lines).any? { |path, line, reason| [path, line] == ["lib/sign.rb", 6] && reason.include?("nil raised on refresh") }, lines.inspect)
  end
end
