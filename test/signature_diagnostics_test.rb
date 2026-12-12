# frozen_string_literal: true

require_relative "test_helper"

class SignatureDiagnosticsTest < Minitest::Test
  include FixtureProject

  def test_method_required_by_a_module_self_type
    status, lines, = tydy("delete", "Box#count", "--write", fixture: "self_type")
    assert_equal 3, status, lines.inspect
    assert_includes lines.last.dig("result", "reason"), "sig/box.rbs:9: RBS::ModuleSelfTypeError"
    assert_equal original("lib/box.rb", fixture: "self_type"), file("lib/box.rb")
    assert_equal original("sig/box.rbs", fixture: "self_type"), file("sig/box.rbs")
  end

  def test_the_signature_can_fail_while_the_ruby_file_still_has_a_typing
    tydy(fixture: "self_type")
    before = Tydy::SteepCalls.check(@copy)
    assert_empty before.signature_diagnostics
    File.write(File.join(@copy, "sig/box.rbs"), file("sig/box.rbs").sub("  include Counted\n  def count: () -> Integer", "  include Counted"))
    after = Tydy::SteepCalls.check(@copy)
    assert_empty after.untyped_paths
    path, diagnostic = after.signature_diagnostics.fetch(0)
    assert_equal "sig/box.rbs", path
    assert_equal "RBS::ModuleSelfTypeError", diagnostic.fetch("code")
    assert_equal({ "line" => 9, "column" => 2 }, diagnostic.fetch("start"))
    assert_includes diagnostic.fetch("message"), "count"
    assert_includes after.diagnostics, [path, diagnostic]
  end

  def test_parse_errors_are_attached_to_the_signature
    tydy(fixture: "self_type")
    File.write(File.join(@copy, "sig/box.rbs"), "class Box\n  def count: () ->\n")
    calls = Tydy::SteepCalls.check(@copy)
    path, diagnostic = calls.signature_diagnostics.fetch(0)
    assert_equal "sig/box.rbs", path
    assert_equal "RBS::SyntaxError", diagnostic.fetch("code")
  end
end
