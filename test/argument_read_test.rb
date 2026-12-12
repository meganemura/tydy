# frozen_string_literal: true

# Reordering and promoting a receiver both move a computation past a read.
require "test_helper"

class ArgumentReadTest < Minitest::Test
  include FixtureProject

  def setup
    @copy = Dir.mktmpdir("tea")
    FileUtils.cp_r(File.join(FIXTURES, "tea", "."), @copy)
  end

  def change(*args)
    source = file("lib/ticket.rb")
    signature = file("sig/ticket.rbs")
    status, rows, = tydy(*args, "--write")
    if status == 1
      assert_equal source, file("lib/ticket.rb")
      assert_equal signature, file("sig/ticket.rbs")
      assert kind(rows, "blocker").first["fix"]
    end
    [status, rows]
  end

  def replace(*edits)
    path = "lib/ticket.rb"
    File.write(File.join(@copy, path), edits.reduce(file(path)) { |code, edit| code.sub(*edit) })
  end

  def test_reorder_sees_a_write_in_a_closure
    status, rows = change("reorder", "Ticket#pair", "tea,name")
    assert_equal 1, status, rows.inspect
    assert_match(/may change what another argument reads/, kind(rows, "blocker").first["reason"])
  end

  def test_move_sees_a_write_in_a_closure
    status, rows = change("move", "Ticket#pair", "tea")
    assert_equal 1, status, rows.inspect
    assert_match(/may change what an earlier argument reads/, kind(rows, "blocker").first["reason"])
  end

  def test_read_and_write_in_different_closures_share_a_binding
    replace(["    pair(name, change.call)", "    read = -> { pair(name, change.call) }\n    read.call"])
    status, rows = change("reorder", "Ticket#pair", "tea,name")
    assert_equal 1, status, rows.inspect
    assert_match(/another argument reads/, kind(rows, "blocker").first["reason"])
  end

  def test_move_sees_a_direct_write_in_the_new_receiver
    replace(['name = "jam"; Tea.new', 'Tea.new'], ['change.call', '(name = "jam"; Tea.new)'])
    status, rows = change("move", "Ticket#pair", "tea")
    assert_equal 1, status, rows.inspect
    assert_match(/earlier argument reads/, kind(rows, "blocker").first["reason"])
  end

  def test_move_cannot_cross_an_instance_variable_read
    replace(['name = "tea"', '@name = "tea"'], ['name = "jam"', '@name = "jam"'],
            ['pair(name, change.call)', 'pair(@name, change.call)'])
    path = "sig/ticket.rbs"
    File.write(File.join(@copy, path), file(path).sub("class Ticket", "class Ticket\n  @name: String"))
    status, rows = change("move", "Ticket#pair", "tea")
    assert_equal 1, status, rows.inspect
    assert_match(/earlier argument reads/, kind(rows, "blocker").first["reason"])
  end

  def test_shadowing_block_parameter_is_a_different_binding
    replace(["-> {", "->(name) {"], ["change.call)", 'change.call("other"))'])
    status, rows = change("reorder", "Ticket#pair", "tea,name")
    assert_equal 0, status, rows.inspect
    assert_includes file("lib/ticket.rb"), 'pair(change.call("other"), name)'
  end

  def test_move_can_cross_an_independent_read
    replace(['name = "jam"', 'other = "jam"'])
    status, rows = change("move", "Ticket#pair", "tea")
    assert_equal 0, status, rows.inspect
    assert_includes file("lib/ticket.rb"), "change.call.pair(name)"
  end
end
