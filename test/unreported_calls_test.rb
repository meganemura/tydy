# frozen_string_literal: true

require "test_helper"
require "open3"

class UnreportedCallsTest < Minitest::Test
  include FixtureProject

  def project(expression)
    copy
    ruby = <<~CODE
      class Sticker
        def text = "sale"
        def self.read(s)
          #{expression}
        end
      end
    CODE
    sig = "class Sticker\n  def text: () -> String\n  def self.read: (Sticker s) -> String\nend\n"
    File.write(File.join(@copy, "lib/sticker.rb"), ruby)
    File.write(File.join(@copy, "sig/sticker.rbs"), sig)
    [ruby, sig]
  end

  def test_an_inner_call_cannot_cover_a_missing_outer_call
    project("s.text.text")
    calls = Tydy::Calls.check(@copy, command: [ENV.fetch("TYDY_TEST_CHECKER", "steep")])
    file = calls.files.find { _1["path"] == "lib/sticker.rb" }
    entries = file.fetch("calls").select { _1["method_name"] == "text" }
    assert_equal 2, entries.size
    file.fetch("calls").delete(entries.max_by { _1.fetch("end").fetch("column") })
    path = File.join(@copy, "calls.json")
    File.write(path, JSON.generate(calls.json))
    status, rows, = tydy("refs", "Sticker#text", "--calls", path)
    assert_equal 1, status, rows.inspect
    assert kind(rows, "blocker").any? { _1["reason"].include?("did not report the call") }, rows.inspect
  end

  def test_missing_parallel_assignment_to_a_writer
    project("case s; in Sticker => q then q.text, rest = 'red', 1; end; 'sale'")
    ruby = file("lib/sticker.rb").sub('def text = "sale"', 'def text=(value); @text = value; end')
    sig = file("sig/sticker.rbs").sub("def text: ()", "def text=: (String)")
    File.write(File.join(@copy, "lib/sticker.rb"), ruby)
    File.write(File.join(@copy, "sig/sticker.rbs"), sig)
    status, rows, = tydy("rename", "Sticker#text=", "caption=", "--strict", "--write")
    assert_equal 1, status, rows.inspect
    assert kind(rows, "blocker").any? { _1["line"] == 4 }, rows.inspect
    assert_equal ruby, file("lib/sticker.rb")
    assert_equal sig, file("sig/sticker.rbs")
  end

  def test_a_pattern_arm_cannot_leave_the_old_name
    ["case s; in Sticker => q then q.text; end",
     "case s; in Sticker then s.text; end",
     "case [s]; in [q] then q.text; end",
     "case s; in Sticker => q then q.text ||= 'new'; end",
     "case {a: s}; in {a:} then a.text; end",
     "s.text; case s; in Sticker => q then q.text; end"].each do |expr|
      ruby, sig = project(expr)
      status, rows, = tydy("rename", "Sticker#text", "caption", "--strict", "--write")
      assert_equal 1, status, [expr, rows].inspect
      assert kind(rows, "blocker").any? { _1["line"] == 4 }, rows.inspect
      assert_equal ruby, file("lib/sticker.rb")
      assert_equal sig, file("sig/sticker.rbs")
      out, result = Open3.capture2e(RbConfig.ruby, "-r./lib/sticker.rb", "-e",
        "print Sticker.read(Sticker.new)", chdir: @copy)
      assert result.success?, out
      assert_equal "sale", out
    end
  end
end
