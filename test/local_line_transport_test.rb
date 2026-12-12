# frozen_string_literal: true

require "test_helper"

class LocalLineTransportTest < Minitest::Test
  include FixtureProject

  def setup
    @copy = Dir.mktmpdir("tydy")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
  end

  def test_allows_multiline_inlining_when_each_observed_line_stays_the_same
    source = repeated_string_source("[saved, saved, early, __LINE__, __LINE__]")
    signature = "class Tray\n  def value: () -> [String, String, Integer, Integer, Integer]\nend\n"

    status, rows, actual = edit(source, signature, "inline-local", "lib/tray.rb:5")

    assert_equal 0, status, rows.inspect
    expected = source.sub("    saved = \"tea\n\"\n", "").gsub("saved", "\"tea\n\"")
    assert_equal expected, actual
    assert_equal [["tea\n", "tea\n", 4, 7, 7], true, true], observed_strings(actual)
    assert_equal observed_strings(source), observed_strings(actual)
  end

  def test_refuses_when_only_the_line_between_two_reads_changes
    source = repeated_string_source("[saved, __LINE__, saved, early, __LINE__]")
    signature = "class Tray\n  def value: () -> [String, Integer, String, Integer, Integer]\nend\n"

    status, rows, actual = edit(source, signature, "inline-local", "lib/tray.rb:5")

    assert_equal 1, status, rows.inspect
    assert_equal "__LINE__ could change when source lines move", kind(rows, "blocker").fetch(0)["reason"]
    assert_empty kind(rows, "edit")
    assert_equal source, actual
    forced = source.sub("    saved = \"tea\n\"\n", "").gsub("saved", "\"tea\n\"")
    assert_equal source.count("\n"), forced.count("\n")
    assert_equal [["tea\n", 7, "tea\n", 4, 7], true, true], observed_strings(source)
    assert_equal [["tea\n", 6, "tea\n", 4, 7], true, true], observed_strings(forced)
  end

  def test_refuses_to_move_the_observed_expression_itself
    source = <<~CODE
      class Tray
        def use(value) = value
        def value
          use(
            __LINE__
          )
        end
      end
    CODE
    signature = "class Tray\n  def use: (Integer) -> Integer\n  def value: () -> Integer\nend\n"

    status, rows, actual = edit(source, signature, "extract-local", "lib/tray.rb:5", "__LINE__", "saved")

    assert_equal 1, status, rows.inspect
    assert_equal "__LINE__ could change when source lines move", kind(rows, "blocker").fetch(0)["reason"]
    assert_empty kind(rows, "edit")
    assert_equal source, actual
  end

  def test_leaves_a_changed_file_untouched_after_planning
    source = repeated_string_source("[saved, saved, early, __LINE__, __LINE__]")
    path = "lib/tray.rb"
    full = File.join(@copy, path)
    File.binwrite(full, source)
    plan = Tydy::InlineLocal.new(Tydy::Source.new(@copy, [path]), path, 5)
    assert plan.ok?, plan.blockers.inspect

    changed = "# Added while the edit was being planned\n" + source
    File.binwrite(full, changed)

    error = assert_raises(Tydy::Error) { plan.write }
    assert_includes error.message, "changed since the local edit was planned"
    assert_equal changed.b, File.binread(full)
  end

  private

  def edit(source, signature, *args)
    File.write(File.join(@copy, "sig/tray.rbs"), signature)
    path = File.join(@copy, "lib/tray.rb")
    File.write(path, source)
    status, rows, = tydy(*args, "--write")
    [status, rows, File.read(path)]
  end

  def repeated_string_source(layout)
    <<~'CODE'.sub("LAYOUT", layout)
      # frozen_string_literal: true
      class Tray # 🍵
        def value
          early = __LINE__
          saved = "tea
      "
          LAYOUT
        end
      end
    CODE
  end

  def observed_strings(source)
    scope = Module.new
    scope.module_eval(source)
    values = scope.const_get(:Tray).new.value
    left, right = values.grep(String)
    [values, left.equal?(right), left.frozen?]
  end
end
