# frozen_string_literal: true

require "test_helper"

class DropAssertionTest < Minitest::Test
  include FixtureProject

  def setup
    @copy = Dir.mktmpdir("tydy")
    %w[lib sig].each { FileUtils.mkdir_p(File.join(@copy, _1)) }
    %w[Steepfile lib/price_tag.rb sig/price_tag.rbs].each { write(_1, original(_1)) }
  end

  def test_only_the_assertion_changes_after_the_preview
    before = source
    assert_equal "TEA\n", label
    status, lines, = tydy("drop-assertion", "lib/price_tag.rb:4")
    assert_equal 0, status, lines.inspect
    assert_equal "possible", lines.last.dig("result", "verdict")
    assert_equal before, source
    status, lines, = change
    assert_equal 0, status, lines.inspect
    assert_equal "checked", lines.last.dig("result", "proof")
    assert_equal before.sub(" #: String", ""), source
    assert_equal original("sig/price_tag.rbs"), file("sig/price_tag.rbs")
    assert_equal "TEA\n", label
  end

  def test_another_method_can_use_the_same_local_name
    write("lib/other.rb", source.sub("PriceTag", "Other"))
    write("sig/other.rbs", file("sig/price_tag.rbs").sub("PriceTag", "Other"))
    initial = file("lib/other.rb")
    status, lines, = change
    assert_equal 0, status, lines.inspect
    assert_equal initial, file("lib/other.rb")
  end

  def test_an_unparsed_file_stops_the_write
    write("lib/broken.rb", "class Broken\n")
    refused
  end

  def test_rejects_a_cached_checker_result
    status, _, err = tydy("drop-assertion", "lib/price_tag.rb:4", "--calls", "snapshot.json")
    assert_equal 2, status
    assert_includes err, "omit --calls"
  end

  def test_checks_reads_in_nested_blocks_and_preserves_other_comments
    write("lib/price_tag.rb", source.sub("text.upcase", "[text].map { text.upcase }.join # leave this"))
    status, lines, = change
    assert_equal 0, status, lines.inspect
    assert_includes source, "text.upcase }.join # leave this"
  end

  def test_a_change_only_at_a_later_read_fails_the_recheck
    write("lib/price_tag.rb", source.sub("text.upcase", "text + text"))
    steep = Tydy::SteepCalls.new(@copy)
    before = steep.calls
    plan = Tydy::DropAssertion.new(Tydy::Source.new(@copy, before.ruby_paths), "lib/price_tag.rb", 4, steep, before)
    assert plan.ok?, plan.blockers.inspect
    plan.write
    check = Tydy::SteepCalls.new(@copy)
    after = check.calls
    assert_empty plan.differences(after, check)
    original_type = check.method(:type_at)
    last_read = source.rindex("text")
    check.define_singleton_method(:type_at) do |path, first, last|
      first == last_read ? "::Object" : original_type.call(path, first, last)
    end
    refute_empty plan.differences(after, check)
  end

  def test_checks_the_generated_signature
    write("lib/price_tag.rb", source.sub(/^# .+$/, "# rbs_inline: enabled"))
    before = generated
    status, lines, = change
    assert_equal 0, status, lines.inspect
    refute_empty before
    assert_equal before, generated
  end

  def test_an_empty_array_needs_its_element_type
    write("lib/price_tag.rb", source.sub("label.strip #: String", "[] #: Array[String]").sub("text.upcase", "text.join"))
    refused
  end

  def test_widening_even_without_a_call_of_the_local
    write("lib/price_tag.rb", source.sub("#: String", "#: String?").sub("text.upcase", "text || label"))
    refused
  end

  def test_untyped_is_never_evidence
    write("lib/price_tag.rb", source.sub("#: String", "#: untyped"))
    refused
  end

  def test_preserves_explanations_and_multistatement_lines
    initial = source
    ["text = label.strip #: String # label for display", "text = label.strip # cleaned", "label.strip; text = label #: String"].each do |text|
      write("lib/price_tag.rb", initial.sub("text = label.strip #: String", text))
      refused
    end
  end

  def test_refuses_another_write_even_inside_a_block
    write("lib/price_tag.rb", source.sub("text.upcase", "[label].each { text = label }\n    text.upcase"))
    refused
  end

  def test_refuses_a_parameter_assignment
    write("lib/price_tag.rb", source.gsub("text", "label"))
    refused
  end

  def test_a_constant_is_not_a_local_assertion
    write("lib/price_tag.rb", "class PriceTag\n  LABEL = 'tea' #: String\nend\n")
    refused(2)
  end

  def test_restores_the_source_when_the_fresh_check_loses_the_file
    write("Steepfile", <<~CODE)
      target :lib do
        signature "sig"
        check "lib" if File.read(#{File.join(@copy, "lib/price_tag.rb").inspect}).include?("#: String")
      end
    CODE
    before = source
    status, lines, = change
    assert_equal 3, status, lines.inspect
    assert_equal "not the same, put back", lines.last.dig("result", "verdict")
    assert_equal before, source
  end

  private

  def change(line = 4)
    tydy("drop-assertion", "lib/price_tag.rb:#{line}", "--write")
  end

  def refused(line = 4)
    before = source
    status, lines, = change(line)
    assert_equal 1, status, lines.inspect
    assert kind(lines, "blocker").first.fetch("fix")
    assert_equal before, source
  end

  def source
    file("lib/price_tag.rb")
  end

  def write(path, text)
    File.write(File.join(@copy, path), text)
  end

  def generated
    out, err, status = Open3.capture3("rbs-inline", "lib/price_tag.rb", chdir: @copy)
    assert status.success?, err
    out
  end

  def label
    out, error, status = Open3.capture3(RbConfig.ruby, "-rlib/price_tag", "-I.", "-e", 'puts PriceTag.new.print_label(" tea ")', chdir: @copy)
    assert status.success?, error
    out
  end
end
