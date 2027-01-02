# frozen_string_literal: true

require "test_helper"
require "rbconfig"

# A local that a block, a loop, or a rescue writes again keeps the type of
# its first write in the checker. Each body of Desk#pick below is renamed in,
# and run before and after where the rename is written.
class RewrittenLocalsTest < Minitest::Test
  include FixtureProject

  RUBY = "lib/desk.rb"

  def rename(body, *args)
    copy("rewritten")
    File.write(File.join(@copy, RUBY), original(RUBY, fixture: "rewritten").sub("def pick(list)\n", "def pick(list)\n#{body.gsub(/^/, "    ")}\n"))
    tydy("rename", "Pen#label", "title", "--write", *args, fixture: "rewritten")
  end

  def run_pick
    out, = Open3.capture2e(RbConfig.ruby, "-r", File.join(@copy, RUBY), "-e", "p Desk.new.pick([1, 2])")
    out
  end

  def each_body(bodies)
    bodies.each do |label, body|
      yield label, body
    ensure
      FileUtils.rm_rf(@copy) if @copy
      @copy = nil
    end
  end

  HIDDEN = {
    "a block" => "one = Pen.new\nlist.each { one = Cup.new }\none.label",
    "a lambda" => "one = Pen.new\ngo = -> { one = Cup.new }\ngo.call\none.label",
    "a loop" => "one = Pen.new\none = Cup.new while list.shift\none.label",
    "a for" => "one = Pen.new\nfor i in list do one = Cup.new end\none.label",
    "a rescue" => "one = Pen.new\nbegin\n  raise \"x\"\nrescue RuntimeError\n  one = Cup.new\nend\none.label",
    "an ensure" => "one = Pen.new\nbegin\n  1\nensure\n  one = Cup.new\nend\none.label",
    "a pattern" => "one = Pen.new\ncase { a: Cup.new }\nin { a: one } then 1\nend\none.label",
    "a list" => "one = Pen.new\nlist.each { one, _ = Cup.new, 1 }\none.label",
    "an untyped value" => "one = Pen.new\nlist.each { one = [Cup.new, list].first }\none.label",
    "a value in a condition" => "one = Pen.new\nlist.each { |i| one = i > 1 ? Cup.new : Pen.new }\none.label",
    "a write after the block" => "one = Pen.new\ngo = -> { one.label }\none = Cup.new\ngo.call",
    "the other class inside the block" => "one = Cup.new\nlist.map do\n  one = Pen.new\n  one.label\nend",
    "the next round" => "one = Pen.new\nout = []\nlist.each do\n  out << one.label\n  one = Cup.new\nend\nout",
    "another local" => "one = Pen.new\nlist.each { one = Cup.new }\ntwo = one\ntwo.label",
    "a call between" => "one = Pen.new\nlist.each { one = Cup.new }\none.cap.label",
    "the block of a call" => "one = Pen.new\nlist.each { one = Cup.new }\none.then { |it| it.label }",
    "a class below first" => "one = Quill.new\nlist.each { one = Cup.new }\none.label",
    "a block's parameter" => "[Pen.new].map do |one|\n  go = -> { one.label }\n  one = Cup.new\n  go.call\nend",
    "a retry" => "n = 0\none = Pen.new\nbegin\n  n += 1\n  x = one.label\n  one = Cup.new\n  raise \"x\" if n < 2\n  x\nrescue RuntimeError\n  retry\nend",
    "what a list holds" => "one = [Pen.new]\nlist.each { one = [Cup.new] }\none.first.label",
    "the elements of a list" => "one = [Pen.new]\nlist.each { one = [Cup.new] }\none.map { |x| x.label }",
    "a symbol on a list" => "one = [Pen.new]\nlist.each { one = [Cup.new] }\none.map(&:label)",
    "what a hash holds" => "one = { a: Pen.new }\nlist.each { one = { a: Cup.new } }\none.fetch(:a).label",
    "an assignment that may not run" => "one = Pen.new\nlist[0] ||= (one = Cup.new)\none.label",
    "two that may not run" => "one = Pen.new\na = b = nil\na ||= (b ||= (one = Cup.new))\none.label",
    "an assignment behind a safe call" => "one = Pen.new\nlist&.default ||= (one = Cup.new)\none.label",
    "the first write on the other class" => "one = Cup.new\nlist.each { one = Pen.new }\none.label"
  }.freeze

  SEEN = {
    "the same class" => "one = Pen.new\nlist.each { one = Pen.new }\none.label",
    "a class below" => "one = Pen.new\nlist.each { one = Quill.new }\none.label",
    "writes one after the other" => "one = Cup.new\none = Pen.new\none.label",
    "a write right before the read" => "one = Pen.new\none = Cup.new while list.shift\none = Pen.new\none.label",
    "a branch" => "one = list.any? ? Pen.new : Quill.new\none.label",
    "a list of the same class" => "one = [Pen.new]\nlist.each { one = [Quill.new, Pen.new] }\none.each { |x| x.label }",
    "a hash of the same class" => "one = { a: Pen.new }\nlist.each { one = { a: Pen.new } }\none.fetch(:a).label",
    "a list emptied" => "one = [Pen.new]\nlist.each { one = [] }\none.each { |x| x.label }",
    "an assignment that may not run" => "one = Pen.new\nlist[0] ||= (one = Quill.new)\none.label",
    "one write" => "one = Pen.new\nlist.map { one.label }"
  }.freeze

  def test_a_write_that_the_checker_does_not_follow_refuses
    each_body(HIDDEN) do |label, body|
      before = rename(body).then { |status, lines| refute_equal [0, []], [status, kind(lines, "blocker")], label; file(RUBY) }
      assert_includes before, "def label = \"pen\"", label
    end
  end

  def test_a_write_of_the_same_type_is_written
    each_body(SEEN) do |label, body|
      status, lines, = rename(body)
      assert_equal [], kind(lines, "blocker"), label
      assert_equal 0, status, label
      assert_includes file(RUBY), "title", label
      refute_includes run_pick, "NoMethodError", label
    end
  end

  def test_the_reason_names_the_local_and_the_line
    _, lines, = rename(HIDDEN.fetch("a block"))
    assert_includes kind(lines, "blocker").map { [_1["line"], _1["reason"]] },
      [22, "the type checker may not follow the write of one at line 21, so the call may run on an object of another class than ::Pen"]
  end
end
