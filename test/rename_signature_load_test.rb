# frozen_string_literal: true

require "test_helper"

class RenameSignatureLoadTest < Minitest::Test
  include FixtureProject

  def test_a_missing_superclass_can_hide_the_signature_even_without_callers
    @copy = Dir.mktmpdir("tydy")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
    source = "class Desk\n  def item = 1\nend\n"
    signature = "class Desk\n  def item: () -> Integer\nend\n"
    broken = signature + "class Broken < NoSuchType\nend\n"
    File.write(File.join(@copy, "lib/desk.rb"), source)
    path = File.join(@copy, "sig/desk.rbs")
    File.write(path, broken)
    args = %w[rename Desk#item choice --strict --write]
    status, rows, = tydy(*args)
    assert_equal 1, status, rows.inspect
    assert_match(/signature problem/, kind(rows, "blocker").first.fetch("reason"))
    assert_empty kind(rows, "edit")
    assert_equal source, file("lib/desk.rb")
    assert_equal broken, file("sig/desk.rbs")

    File.write(path, signature)
    status, rows, = tydy(*args)
    assert_equal 0, status, rows.inspect
    assert_equal source.sub("item", "choice"), file("lib/desk.rb")
    assert_equal signature.sub("item", "choice"), file("sig/desk.rbs")
  end
end
