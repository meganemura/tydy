# frozen_string_literal: true

require "test_helper"

class SplitLocalTest < Minitest::Test
  include FixtureProject

  PATH = "lib/product_code.rb"

  def setup
    @copy = Dir.mktmpdir("tydy")
    %w[lib sig].each { FileUtils.mkdir_p(File.join(@copy, _1)) }
    ["Steepfile", PATH, "sig/product_code.rbs"].each { write(_1, original(_1)) }
  end

  def test_only_the_selected_role_changes_and_the_preview_does_not_write
    before = exercise
    status, lines, = tydy("split-local", "#{PATH}:7", "segments")
    assert_equal 0, status, lines.inspect
    assert_equal "possible", lines.last.dig("result", "verdict")
    assert_equal [7, 8, 8, 9], kind(lines, "edit").map { _1.fetch("line") }
    assert_equal original(PATH), file(PATH)
    accept(7)
    assert_equal original(PATH).lines.map.with_index { |s, i| (6..8).include?(i) ? s.gsub("parts", "segments") : s }.join, file(PATH)
    assert_equal original("sig/product_code.rbs"), file("sig/product_code.rbs")
    assert_equal before, exercise
    assert_equal "[\"Tea + Jam\", \"Shop/Tea\", :split, :prefix, \"missing\"]\n", before
  end

  def test_the_same_spelling_in_another_method_stays_unchanged
    other = "  def count(text)\n    parts = text.split('/')\n    parts.size\n  end\n"
    write(PATH, original(PATH).sub("  def captured", other + "  def captured"))
    write("sig/product_code.rbs", file("sig/product_code.rbs").sub("  def captured", "  def count: (String) -> Integer\n  def captured"))
    accept(7)
    assert_includes file(PATH), other
  end

  def test_reparsing_detects_a_block_write_that_would_target_the_new_binding
    body("parts = text\nparts = parts.strip\n[text].each { |word| segments = word }\nparts")
    refused(4, "segments", "parses")
  end

  def test_the_first_assignment_can_be_selected
    accept(4)
    assert_includes file(PATH), 'return segments.join(" + ") if segments.size > 1'
    assert_includes file(PATH), 'parts = text.delete_prefix'
  end

  def test_a_write_reads_the_previous_value_even_at_the_next_assignment
    body("parts = text\nparts = parts.strip\nparts = parts.upcase\nparts")
    accept(4)
    assert_includes file(PATH), "parts = text\n    segments = parts.strip\n    parts = segments.upcase\n    parts"
  end

  def test_a_captured_variable_must_keep_one_binding
    assert_equal "[2, 2]\n", run_code("p ProductCode.new.captured")
    refused(15, "latest", "closure")
    assert_equal "[2, 2]\n", run_code("p ProductCode.new.captured")
  end

  def test_refuses_a_parameter_local_or_bare_call_as_the_new_name
    body("taken = text\nparts = text\nparts = parts.upcase\nparts + taken + title")
    %w[text taken].each { |name| refused(5, name, "free local") }
    refused(5, "title", "bare call")
  end

  def test_a_parameter_could_still_be_forwarded_by_super
    body("text = text.strip\ntext = text.upcase\ntext")
    refused(4, "segments", "parameter")
  end

  def test_an_untyped_read_or_snapshot_is_not_enough
    write("sig/product_code.rbs", file("sig/product_code.rbs").sub("(String)", "(untyped)"))
    refused(7, "segments", "type of every read")
    status, _, error = tydy("split-local", "#{PATH}:7", "segments", "--calls", "saved.json")
    assert_equal 2, status
    assert_includes error, "omit --calls"
  end

  def test_a_conditional_write_can_reach_the_same_read
    body("parts = text\nparts = parts.strip\nparts = text if text.empty?\nparts")
    refused(4)
  end

  def test_a_loop_or_exception_path_is_not_straight_line
    body("parts = text\nparts = parts.strip\nwhile parts.empty?\n  break\nend\nparts")
    refused(4)
    body("parts = text\nparts = parts.strip\nparts\nrescue StandardError\n  parts")
    refused(4)
  end

  def test_local_reflection_observes_the_split
    %w[binding eval(text) local_variables].each do |call|
      body("parts = text\nparts = parts.strip\n#{call}\nparts")
      refused(4, "segments", "inspect local")
    end
  end

  def test_shorthand_values_and_type_comments_cannot_change_roles
    body("parts = text\nparts = parts.strip\nformat(parts:)\nparts")
    refused(4, "segments", "implicit")
    body("parts = text\nparts = parts.strip #: String\nparts")
    refused(4, "segments", "type comment")
  end

  def test_a_changed_read_type_alone_would_fail_the_recheck
    steep = Tydy::SteepCalls.new(@copy)
    before = steep.calls
    plan = Tydy::SplitLocal.new(Tydy::Source.new(@copy, before.ruby_paths), PATH, 7, steep, before, name: "segments")
    assert plan.ok?, plan.blockers.inspect
    plan.write
    check = Tydy::SteepCalls.new(@copy)
    after = check.calls
    assert_empty plan.differences(after, check)
    original_type = check.method(:type_at)
    last_read = file(PATH).rindex("segments")
    check.define_singleton_method(:type_at) do |path, first, last|
      first == last_read ? "::Object" : original_type.call(path, first, last)
    end
    refute_empty plan.differences(after, check)
  end

  def test_restores_the_original_when_the_fresh_check_loses_the_file
    write("Steepfile", <<~CODE)
      target :lib do
        signature "sig"
        check "lib" unless File.read(#{File.join(@copy, PATH).inspect}).include?("segments")
      end
    CODE
    status, lines, = tydy("split-local", "#{PATH}:7", "segments", "--write")
    assert_equal 3, status, lines.inspect
    assert_equal "not the same, put back", lines.last.dig("result", "verdict")
    assert_equal original(PATH), file(PATH)
  end

  private

  def write(path, text)
    File.write(File.join(@copy, path), text)
  end

  def body(code)
    lines = original(PATH).lines.drop(1)
    lines[2..7] = code.lines.map { "    #{_1.chomp}\n" }
    write(PATH, lines.join)
  end

  def accept(line)
    status, lines, = tydy("split-local", "#{PATH}:#{line}", "segments", "--write")
    assert_equal 0, status, lines.inspect
    assert_equal "checked", lines.last.dig("result", "proof")
  end

  def refused(line, name = "segments", reason = nil)
    before = file(PATH)
    status, lines, = tydy("split-local", "#{PATH}:#{line}", name, "--write")
    assert_equal 1, status, lines.inspect
    blocker = kind(lines, "blocker").first
    assert blocker.fetch("fix")
    assert_includes blocker.fetch("reason"), reason if reason
    assert_equal before, file(PATH)
  end

  def run_code(code)
    out, err, status = Open3.capture3(RbConfig.ruby, "-I.", "-rlib/product_code", "-e", code, chdir: @copy)
    assert status.success?, err
    out
  end

  def exercise
    run_code(<<~CODE)
      shop = ProductCode.new
      events = [shop.describe("Tea & Jam"), shop.describe("::Shop::Tea::Item")]
      input = Object.new
      input.define_singleton_method(:split) { |_| events << :split; ["Tea"] }
      input.define_singleton_method(:delete_prefix) { |_| events << :prefix; raise "missing" }
      begin
        shop.describe(input)
      rescue RuntimeError => e
        events << e.message
      end
      p events
    CODE
  end
end
