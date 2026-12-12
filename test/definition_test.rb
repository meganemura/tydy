# frozen_string_literal: true

require_relative "test_helper"

class DefinitionTest < Minitest::Test
  include FixtureProject

  def test_deleting_an_interface_implementation_restores_the_def
    status, lines, = tydy("delete", "Box#count", "--write", fixture: "interface")
    assert_equal 3, status, lines.inspect
    # This difference comes straight from RBS even when the checker
    # also reports MethodDefinitionMissing.
    keys = kind(lines, "difference").map { _1["key"] }
    assert_includes keys, "missing implementation of ::Box#count required by RBS"
    assert_equal original("lib/box.rb", fixture: "interface"), file("lib/box.rb")
    assert_equal original("sig/box.rbs", fixture: "interface"), file("sig/box.rbs")
  end

  def test_one_declaration_checked_against_two_class_bodies
    tydy(fixture: "interface")
    ruby = "class Box\n  def count\n    @sum\n  end\nend\n\nclass Box\nend\n"
    rbs = "class Box\n  @sum: Integer\n  def count: () -> Integer\nend\n"
    File.write(File.join(@copy, "lib/box.rb"), ruby)
    File.write(File.join(@copy, "sig/box.rbs"), rbs)
    status, lines, = tydy("encapsulate", "Box", "@sum", "--write")
    assert_equal 1, status, lines.inspect
    assert_includes kind(lines, "blocker").first.fetch("fix"), "combine"
    assert_equal ruby, file("lib/box.rb")
    assert_equal rbs, file("sig/box.rbs")
  end
end
