# frozen_string_literal: true

require "test_helper"

class RenameTypeParamTest < Minitest::Test
  include FixtureProject

  SIG = "sig/parcel_wrap.rbs"
  RUBY_PATH = "lib/parcel_wrap.rb"
  AT = "#{SIG}:2:14"

  def setup
    @copy = Dir.mktmpdir("tydy")
    %w[lib sig].each { FileUtils.mkdir_p(File.join(@copy, _1)) }
    ["Steepfile", RUBY_PATH, SIG].each { write(_1, original(_1)) }
  end

  def test_a_plan_and_write_keep_the_result_exception_and_side_effects
    assert_equal ["gift", [:wrapped, :failed], "bad parcel"], run_wrap
    status, lines, = tydy("rename-type-param", AT, "Item")
    assert_equal 0, status, lines.inspect
    assert_equal "possible", lines.last.dig("result", "verdict")
    assert_equal [14, 18, 29, 35, 42], kind(lines, "edit").map { _1["column"] }
    assert_equal original(SIG), file(SIG)

    status, lines, = tydy("rename-type-param", AT, "Item", "--write")
    assert_equal 0, status, lines.inspect
    assert_equal "checked", lines.last.dig("result", "proof")
    assert_equal original(SIG).gsub(/\bT\b/, "Item"), file(SIG)
    assert_equal original(RUBY_PATH), file(RUBY_PATH)
    assert_equal ["gift", [:wrapped, :failed], "bad parcel"], run_wrap
  end

  def test_rewrites_bounds_and_nested_types_in_only_the_selected_overload
    rbs = <<~RBS
      # Café
      class ParcelWrap[T]
        def wrap: [T, U < Array[T]] (T, U, Array[T], :T) -> T
                | [T] (T) -> T
        def other: [T] (T) -> T
        def stored: () -> T
      end
    RBS
    write(SIG, rbs)
    write(RUBY_PATH, "")
    status, lines, = tydy("rename-type-param", "#{SIG}:3:14", "Element", "--write")
    assert_equal 0, status, lines.inspect
    assert_equal rbs.sub("[T, U < Array[T]] (T, U, Array[T], :T) -> T", "[Element, U < Array[Element]] (Element, U, Array[Element], :T) -> Element"), file(SIG)
  end

  def test_rewrites_type_variables_at_the_root_of_both_bounds
    rbs = <<~RBS
      class ParcelWrap[Outer]
        def wrap: [T, U < T, V > T] (T, U, V) -> T
                | [T] (T) -> T
      end
    RBS
    write(SIG, rbs)
    write(RUBY_PATH, "")

    status, lines, = tydy("rename-type-param", AT, "Item", "--write")

    assert_equal 0, status, lines.inspect
    assert_equal rbs.sub("[T, U < T, V > T] (T, U, V) -> T", "[Item, U < Item, V > Item] (Item, U, V) -> Item"), file(SIG)
  end

  def test_rejects_capture_but_allows_a_qualified_class
    rbs = "class Result\nend\nclass ParcelWrap\n  def wrap: [T] (T, Result) -> T\nend\n"
    write(SIG, rbs)
    write(RUBY_PATH, "")
    at = "#{SIG}:4:14"
    refused(at, "Result", "capture")
    write(SIG, rbs.sub(", Result", ", ::Result"))
    status, lines, = tydy("rename-type-param", at, "Result", "--write")
    assert_equal 0, status, lines.inspect
    assert_includes file(SIG), "[Result] (Result, ::Result) -> Result"
  end

  def test_refuses_existing_type_parameters_and_positions_other_than_a_declaration
    write(SIG, "class ParcelWrap[Outer]\n  def wrap: [T, U] (T, U) -> Outer\nend\n")
    write(RUBY_PATH, "")
    refused(AT, "U", "conflict")
    refused(AT, "Outer", "conflict")
    refused(AT, "T", "conflict")
    refused(AT, "item", "name")
    refused("#{SIG}:1:18", "Item", "starts here")
    refused("#{SIG}:2:21", "Item", "starts here")
    refused("#{SIG}:90:3", "Item", "starts here")
  end

  def test_an_interface_declaration_parameter_cannot_be_captured
    write(SIG, "interface _Wrapper[Outer]\n  def wrap: [T] (T) -> Outer\nend\n")
    write(RUBY_PATH, "")
    refused(AT, "Outer", "conflict")
  end

  def test_refuses_generated_linked_published_and_invalid_signatures
    write(SIG, "# Generated from parcel_wrap.rb\n" + original(SIG))
    refused("#{SIG}:3:14", "Item", "generated")
    write(SIG, original(SIG).sub(" -> T\n", " ->\n"))
    refused(AT, "Item", "diagnostics")
    write(SIG, original(SIG))
    File.symlink(File.join(@copy, SIG), File.join(@copy, "sig/linked.rbs"))
    refused("sig/linked.rbs:2:14", "Item", "linked")
    File.unlink(File.join(@copy, "sig/linked.rbs"))
    write("shop.gemspec", "")
    refused(AT, "Item", "publish")
  end

  def test_a_lost_ruby_file_restores_the_signature_even_when_it_had_no_calls
    write("Steepfile", <<~CODE)
      target :lib do
        signature "sig"
        check "lib" unless File.read(#{File.join(@copy, SIG).inspect}).include?("[Item]")
      end
    CODE
    status, lines, = tydy("rename-type-param", AT, "Item", "--write")
    assert_equal 3, status, lines.inspect
    assert_equal "not the same, put back", lines.last.dig("result", "verdict")
    assert_equal original(SIG), file(SIG)
    assert_equal ["gift", [:wrapped, :failed], "bad parcel"], run_wrap
  end

  def test_postwrite_comparison_checks_diagnostics_in_other_signatures_and_exact_call_results
    write("sig/other.rbs", "class Other\nend\n")
    write("lib/call.rb", 'ParcelWrap.new.wrap("gift") { |item| item }' + "\n")
    before = Tydy::SteepCalls.check(@copy)
    plan = Tydy::RenameTypeParam.new(before, Tydy::Source.new(@copy, before.ruby_paths), at: AT, to: "Result")
    assert plan.ok?, plan.blockers.inspect
    plan.write
    after = Tydy::SteepCalls.check(@copy)
    assert_empty plan.differences(after)
    signature = after.files.find { _1["path"] == "sig/other.rbs" }
    signature.fetch("diagnostics") << { "code" => "RBS::SyntaxError", "message" => "unexpected token" }
    refute_empty plan.differences(after)
    signature.fetch("diagnostics").pop
    after.named("wrap").first.data["return_type"] = "::Integer"
    refute_empty plan.differences(after)
  end

  def test_refuses_a_saved_snapshot
    status, _, err = tydy("rename-type-param", AT, "Item", "--calls", "old.json")
    assert_equal 2, status
    assert_includes err, "omit --calls"
  end

  private

  def run_wrap
    scope = Module.new
    scope.module_eval(file(RUBY_PATH))
    wrapper = scope.const_get(:ParcelWrap).new
    events = []
    value = wrapper.wrap("gift") { |item| events << :wrapped; item }
    begin
      wrapper.wrap("sale") { events << :failed; raise ArgumentError, "bad parcel" }
    rescue ArgumentError => e
      [value, events, e.message]
    end
  end

  def refused(at, name, reason)
    before = file(SIG)
    status, lines, = tydy("rename-type-param", at, name, "--write")
    assert_equal 1, status, lines.inspect
    assert_includes kind(lines, "blocker").first.fetch("reason"), reason
    assert_equal before, file(SIG)
  end

  def write(path, text)
    File.write(File.join(@copy, path), text)
  end
end
