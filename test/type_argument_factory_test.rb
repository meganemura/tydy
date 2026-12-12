# frozen_string_literal: true

require "test_helper"

class TypeArgumentFactoryTest < Minitest::Test
  include FixtureProject

  SOURCE = <<~'RUBY'
    module Lib
      Data = ::Data
    end
    class Probe
      def pick(value) = value
      def build
        BODY
      end
    end
  RUBY

  SIGNATURE = <<~RBS
    module Lib
      class Data = ::Data
    end
    class Probe
      type field = Symbol
      type kept = field
      def pick: [A] (Symbol) -> Symbol
      def build: () -> untyped
    end
  RBS

  def setup
    @copy = Dir.mktmpdir("tydy-type-argument-factory")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
    File.write(File.join(@copy, "sig/items.rbs"), SIGNATURE)
  end

  def test_preserves_ignored_arguments_in_builtin_factories
    verify("Data.define(\n      pick(:label) # $ field\n    )")
  end

  def test_preserves_ignored_arguments_in_root_qualified_data
    verify("::Data.define(\n      pick(:label) # $ field\n    )")
  end

  def test_preserves_ignored_arguments_in_struct
    verify("Struct.new(\n      pick(:label), # $ field\n      keyword_init: true\n    )")
  end

  def test_expands_the_argument_in_a_namespace_alias_of_data
    verify("Lib::Data.define(\n      pick(:label) # $ field\n    )", ":label")
  end

  def test_expands_the_inner_argument_when_the_factory_has_an_argument_too
    verify("Data.define( # $ untyped\n      pick(:label) # $ field\n    )", ":label")
  end

  def test_expands_the_inner_argument_when_the_factory_has_a_trailing_assertion
    verify("Data.define(\n      pick(:label) # $ field\n    ) #: untyped", ":label")
  end

  def test_only_expands_the_attached_argument_in_the_block_body
    verify("Data.define(\n      pick(:label) # $ field\n    ) do\n      Probe.new.pick(:member) # $ field\n    end", ":member")
  end

  def test_detects_an_argument_moving_between_calls
    source = SOURCE.sub("BODY", "Lib::Data.define(\n      pick(:left), # $ field\n      pick(:right)\n    )")
    path = File.join(@copy, "lib/items.rb")
    File.write(path, source)
    before = Tydy::SteepCalls.check(@copy, type_arguments: true)
    plan = Tydy::TypeAlias.new(before, Tydy::Source.new(@copy, before.ruby_paths), name: "Probe::field")
    assert plan.ok?
    plan.write
    moved = File.read(path).sub(", # $ ::Symbol\n", ",\n").sub("pick(:right)", "pick(:right) # $ ::Symbol")
    File.write(path, moved)
    after = Tydy::SteepCalls.check(@copy, type_arguments: true)

    assert_includes plan.differences(after), ["explicit type argument sites in lib/items.rb", 1, 1]
  end

  def test_refuses_a_reference_in_a_ruby_file_outside_the_checker
    source = SOURCE.sub("BODY", "pick(:label) # $ field")
    File.write(File.join(@copy, "outside.rb"), source)

    status, rows, = tydy("inline-type", "Probe::field", "--write")

    assert_equal 1, status, rows.inspect
    assert_includes kind(rows, "blocker").map { _1["reason"] }, "cannot read the explicit type arguments"
    assert_equal source, file("outside.rb")
    assert_equal SIGNATURE, file("sig/items.rbs")
  end

  def test_refuses_a_reference_in_a_target_that_steep_cannot_type
    source = "# @type var x: [\n" + SOURCE.sub("BODY", "pick(:label) # $ field")
    File.write(File.join(@copy, "lib/items.rb"), source)
    before = Tydy::SteepCalls.check(@copy, type_arguments: true)
    assert_includes before.untyped_paths, "lib/items.rb"

    status, rows, = tydy("inline-type", "Probe::field", "--write")

    assert_equal 1, status, rows.inspect
    assert_includes kind(rows, "blocker").map { _1["reason"] }, "cannot read the explicit type arguments"
    assert_equal source, file("lib/items.rb")
    assert_equal SIGNATURE, file("sig/items.rbs")
  end

  def test_detects_signature_errors_after_the_edit
    File.write(File.join(@copy, "lib/items.rb"), SOURCE.sub("BODY", "pick(:label) # $ field"))
    before = Tydy::SteepCalls.check(@copy, type_arguments: true)
    plan = Tydy::TypeAlias.new(before, Tydy::Source.new(@copy, before.ruby_paths), name: "Probe::field")
    assert plan.ok?
    plan.write
    File.open(File.join(@copy, "sig/items.rbs"), "a") { _1.puts "type invalid = missing" }
    after = Tydy::SteepCalls.check(@copy, type_arguments: true)

    assert_match(/signature error after the write/, after.unloaded(before))
    assert plan.differences(after).any? { |key, _, _| key.include?("RBS::UnknownTypeName") }
  end

  private

  def verify(body, changed = nil)
    source = SOURCE.sub("BODY", body)
    File.write(File.join(@copy, "lib/items.rb"), source)
    status, rows, = tydy("inline-type", "Probe::field", "--write")
    expected = changed ? source.sub("pick(#{changed}) # $ field", "pick(#{changed}) # $ ::Symbol") : source

    assert_equal 0, status, rows.inspect
    assert_equal expected, file("lib/items.rb")
    assert_equal SIGNATURE.sub("  type field = Symbol\n", "").sub("type kept = field", "type kept = (::Symbol)"),
                 file("sig/items.rbs")
  end
end
