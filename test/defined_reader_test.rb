# frozen_string_literal: true

# A new private method can affect an untouched availability check.
require "test_helper"

class DefinedReaderTest < Minitest::Test
  include FixtureProject

  def check(probe, reason, param: nil, extra: nil, extract: false, result: "String?")
    @copy = Dir.mktmpdir("defined")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
    source = <<~CODE
      class Ticket
        def label
          @title
        end
        def run#{param ? "(#{param.first})" : ""}
          #{probe}
        end
      end
    CODE
    signature = <<~RBS
      class Ticket
        @title: String?
        def label: () -> String?
        def run: (#{param&.last}) -> #{result}
      end
    RBS
    File.write(File.join(@copy, "lib/ticket.rb"), source)
    File.write(File.join(@copy, "sig/ticket.rbs"), signature)
    File.write(File.join(@copy, "other.rb"), extra) if extra
    command = extract ? ["extract", "lib/ticket.rb:3", "title"] : ["encapsulate", "Ticket", "@title"]
    status, rows, = tydy(*command, "--write")
    if reason
      assert_equal 1, status, rows.inspect
      blocker = kind(rows, "blocker").fetch(0)
      assert_equal reason, blocker["reason"]
      assert_equal extra ? "other.rb" : "lib/ticket.rb", blocker["path"]
      assert_equal extra ? 2 : 6 + probe.count("\n"), blocker["line"]
      assert blocker["fix"]
      assert_equal extra, file("other.rb") if extra
      assert_equal source, file("lib/ticket.rb")
      assert_equal signature, file("sig/ticket.rbs")
    else
      assert_equal 0, status, rows.inspect
      assert_includes file("lib/ticket.rb"), "def label\n    title\n"
      assert_includes file("lib/ticket.rb"), probe
    end
  end

  def test_copying_the_target_before_changing_the_source
    check("key = :title\n    saved = key\n    key = :label\n    send(saved)",
          "send may observe the new private method title", extract: true)
  end

  def test_the_saved_symbol_is_not_the_final_source_value
    check("key = :label\n    saved = key\n    key = :title\n    send(saved)", nil)
  end

  def test_an_earlier_guard_can_change_a_copied_symbol
    check("key = :label\n    key = :title if flag\n    saved = key\n    send(saved)",
          "send may observe the new private method title", param: %w[flag bool])
  end

  def test_a_conditional_copy_stays_unresolved
    check("key = :label\n    saved = :title\n    saved = key if flag\n    send(saved)",
          "send reads saved, whose method name is unknown", param: %w[flag bool])
  end

  def test_a_copied_mutable_string_stays_unresolved
    check("key = 'label'\n    saved = key\n    send(saved)",
          "send reads saved, whose method name is unknown", extract: true)
  end

  def test_the_name_can_come_from_a_local_assignment
    check("key = :title\n    send(key)", "send may observe the new private method title", extract: true)
  end

  def test_an_unconditional_overwrite_kills_the_old_name
    check("key = :title\n    key = :label\n    send(key)", nil)
  end

  def test_an_optional_overwrite_can_leave_the_old_name
    check("key = :title\n    key = :label if flag\n    send(key)", "send may observe the new private method title",
          param: %w[flag bool])
  end

  def test_an_optional_overwrite_can_introduce_the_name
    check("key = :label\n    key = :title unless flag\n    send(key)", "send may observe the new private method title",
          param: %w[flag bool], extract: true)
  end

  def test_an_unknown_parameter_is_not_evidence_for_one_name
    check("send(key)", "send reads key, whose method name is unknown", param: %w[key Symbol])
  end

  def test_a_grouped_assignment_can_override_a_previous_name
    check("key = :label\n    send((key = :title; key))", "send reads key, whose method name is unknown", extract: true)
  end

  def test_the_public_visibility_filter_still_applies_to_a_local
    check("key = :title\n    respond_to?(key)", nil, result: "bool")
  end

  def test_send_can_start_calling_the_new_helper
    check("send(:title)", "send may observe the new private method title", extract: true)
  end

  def test_method_can_return_the_new_reader
    check('method("title").call', "method may observe the new private method title")
  end

  def test_a_public_send_can_fail_for_another_reason
    check("public_send(:title)", "public_send may report title as private instead of missing")
  end

  def test_a_public_lookup_can_fail_for_another_reason
    check('public_method("title").call', "public_method may report title as private instead of missing", extract: true)
  end

  def test_sending_an_unrelated_name_is_allowed
    check("send(:label)", nil)
  end

  def test_respond_to_can_include_private_methods
    check("respond_to?(:title, true)", "respond_to? may observe the new private method title", result: "bool")
  end

  def test_the_visibility_flag_can_vary_at_runtime
    check('respond_to?("title", include_all)', "respond_to? may observe the new private method title",
          extract: true, param: %w[include_all bool], result: "bool")
  end

  def test_an_escape_does_not_hide_a_query
    check('respond_to?("ti\x74le", true)', "respond_to? may observe the new private method title", result: "bool")
  end

  def test_parentheses_cannot_hide_a_literal_name
    check("respond_to?((:title), true)", "respond_to? may observe the new private method title", result: "bool")
  end

  def test_parentheses_do_not_change_an_explicit_false
    check("respond_to?(:title, (false))", nil, result: "bool")
  end

  def test_private_method_defined_excludes_ancestors_but_still_checks_the_class
    check("self.class.private_method_defined?(:title, false)", "private_method_defined? may observe the new private method title",
          extract: true, result: "bool")
  end

  def test_respond_to_excludes_private_methods_by_default
    check("respond_to?(:title)", nil, result: "bool")
  end

  def test_respond_to_excludes_private_methods_with_false
    check('respond_to?("title", false)', nil, extract: true, result: "bool")
  end

  def test_another_name_can_still_be_observed
    check("respond_to?(:label, true)", nil, result: "bool")
  end

  def test_method_extraction_cannot_change_a_probe_outside_the_selection
    check("defined?(title)", "defined? observes whether title exists", extract: true)
  end

  def test_method_extraction_reports_the_probe_in_the_subclass_file
    check("defined?(label)", "defined? observes whether title exists", extract: true,
          extra: "class Pass < Ticket\n  def probe = defined?(title)\nend\n")
  end

  def test_method_extraction_preserves_an_untouched_field_probe
    check("defined?(@title)", nil, extract: true)
  end

  def test_reader_cannot_replace_an_observed_instance_variable
    check("defined?(@title)", "defined? observes @title as an instance variable")
  end

  def test_reader_cannot_make_an_absent_method_available
    check("defined?(title)", "defined? observes whether title exists")
  end

  def test_reader_cannot_make_a_nested_call_available
    check("defined?(title().to_s)", "defined? observes whether title exists")
  end

  def test_an_unchecked_subclass_inherits_the_reader
    check("defined?(label)", "defined? observes whether title exists",
          extra: "class Pass < Ticket\n  def probe = defined?(title)\nend\n")
  end

  def test_a_local_of_the_same_name_is_not_a_send
    check("defined?(title)", nil, param: %w[title String])
  end

  def test_an_unrelated_method_can_still_be_probed
    check("defined?(label)", nil)
  end
end
