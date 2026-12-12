# frozen_string_literal: true

require "test_helper"

class RenameTypeTest < Minitest::Test
  include FixtureProject

  def setup
    @copy = Dir.mktmpdir("tydy")
    %w[lib sig].each { FileUtils.mkdir_p(File.join(@copy, _1)) }
    write("Steepfile", original("Steepfile"))
    write("sig/box.rbs", <<~RBS)
      # 商品
      class Box
        type state = :open | :done
        def show: (state state) -> state
      end
    RBS
    write("lib/box.rb", <<~CODE)
      class Box
        def show(state) = state
      end
      puts Box.new.show(:open)
    CODE
  end

  def test_plans_and_renames_resolved_aliases_without_changing_runtime_code
    write("sig/order.rbs", <<~RBS)
      class Order
        type state = Integer
        type info = { state: state, other: Box::state, more: Array[::Box::state?] }
      end
    RBS
    ruby = file("lib/box.rb")
    before = file("sig/box.rbs")
    assert_equal "open\n", run_box
    status, lines, = tydy("rename-type", "Box::state", "status")
    assert_equal 0, status, lines.inspect
    assert_equal "possible", lines.last.dig("result", "verdict")
    assert_equal 5, kind(lines, "edit").size
    assert_equal before, file("sig/box.rbs")

    status, lines, = tydy("rename-type", "Box::state", "status", "--write")
    assert_equal 0, status, lines.inspect
    assert_equal "checked", lines.last.dig("result", "proof")
    assert_equal <<~RBS, file("sig/box.rbs")
      # 商品
      class Box
        type status = :open | :done
        def show: (status state) -> status
      end
    RBS
    assert_equal <<~RBS, file("sig/order.rbs")
      class Order
        type state = Integer
        type info = { state: state, other: Box::status, more: Array[::Box::status?] }
      end
    RBS
    assert_equal ruby, file("lib/box.rb")
    assert_equal "open\n", run_box
  end

  def test_a_type_literal_that_spells_the_alias_is_never_normalized
    write("sig/label.rbs", <<~RBS)
      class Label
        def title: () -> "::Box::state"
      end
    RBS
    write("lib/label.rb", <<~CODE)
      class Label
        def title = "::Box::state"
      end
      Label.new.title
    CODE
    before = Tydy::SteepCalls.check(@copy)
    plan = Tydy::TypeAlias.new(before, Tydy::Source.new(@copy, before.ruby_paths), name: "Box::state", to: "status")
    assert plan.ok?, plan.blockers.inspect
    plan.write
    after = Tydy::SteepCalls.check(@copy)
    assert_empty before.diagnostics
    assert_empty after.diagnostics
    assert_equal "::Box::state", before.named("show").first.data.fetch("return_type")
    assert_equal "::Box::status", after.named("show").first.data.fetch("return_type")
    assert_empty plan.differences(after)
    after.named("title").first.data["return_type"] = '"::Box::status"'
    refute_empty plan.differences(after)
  end

  def test_a_nested_declaration_would_capture_the_renamed_reference
    write("sig/child.rbs", <<~RBS)
      class Box
        class Child
          type status = Integer
          type history = Array[state]
        end
      end
    RBS
    assert_refused "which alias"
  end

  def test_an_existing_use_of_the_new_name_would_change_meaning
    write("sig/parent.rbs", "type status = String\nclass Box\n  type summary = status\nend\n")
    assert_refused "which alias"
  end

  def test_explicit_references_still_reach_their_original_declarations
    write("sig/parent.rbs", "type status = String\nclass Box\n  type summary = [::status, Box::state]\nend\n")
    status, lines, = tydy("rename-type", "::Box::state", "status", "--write")
    assert_equal 0, status, lines.inspect
    assert_includes file("sig/parent.rbs"), "[::status, Box::status]"
  end

  def test_retains_wildcard_and_namespace_imports
    wildcard = "use Box::*\ntype state = Integer\ntype menu = [state, ::state]\n"
    namespace = "use Box as Wrapped\ntype pair = { inside: Wrapped::state, outside: ::state }\n"
    write("sig/wildcard.rbs", wildcard)
    write("sig/namespace.rbs", namespace)

    status, lines, = tydy("rename-type", "Box::state", "status", "--write")

    assert_equal 0, status, lines.inspect
    assert_equal wildcard.sub("[state,", "[status,"), file("sig/wildcard.rbs")
    assert_equal namespace.sub("Wrapped::state", "Wrapped::status"), file("sig/namespace.rbs")
  end

  def test_wildcard_cannot_start_hiding_an_existing_reference
    signature = "use Box::*\ntype status = Integer\ntype summary = [state, status]\n"
    write("sig/wildcard.rbs", signature)
    assert_refused "which alias"
    assert_equal signature, file("sig/wildcard.rbs")
  end

  def test_external_signatures_are_resolved_again_before_the_edit
    checked = Tydy::SteepCalls.check(@copy)
    env = checked.env
    text = "use Box::*\ntype status = Integer\ntype summary = status\n"
    buffer = RBS::Buffer.new(name: Pathname("dependency.rbs"), content: text)
    _, directives, declarations = RBS::Parser.parse_signature(buffer)
    env.add_source(RBS::Source::RBS.new(buffer, directives, declarations))
    before = Tydy::Calls.new(checked.json, env: env.resolve_type_names)
    source = Tydy::Source.new(@copy, before.ruby_paths)
    plan = Tydy::TypeAlias.new(before, source, name: "Box::state", to: "status")

    refute plan.ok?
    assert_includes plan.blockers.first.reason, "which alias"
  end

  def test_a_direct_import_keeps_its_local_key
    explicit = "use Box::state as saved\ntype menu = [saved, Box::state]\n"
    implicit = "use Box::state\ntype record = [state, Box::state]\n"
    write("sig/explicit.rbs", explicit)
    write("sig/implicit.rbs", implicit)

    status, lines, = tydy("rename-type", "Box::state", "status", "--write")

    assert_equal 0, status, lines.inspect
    assert_equal explicit.gsub("Box::state", "Box::status"), file("sig/explicit.rbs")
    expected = implicit.sub("use Box::state", "use Box::status as state").sub("Box::state]", "Box::status]")
    assert_equal expected, file("sig/implicit.rbs")
  end

  def test_a_shadowed_direct_import_is_rewritten_without_changing_its_key
    signature = "use Box::state as saved\nuse Other::*\nmodule Other\n  type saved = Integer\nend\ntype menu = saved\n"
    write("sig/imports.rbs", signature)

    status, lines, = tydy("rename-type", "Box::state", "status", "--write")

    assert_equal 0, status, lines.inspect
    assert_equal signature.sub("Box::state", "Box::status"), file("sig/imports.rbs")
  end

  def test_an_unused_read_only_direct_import_stops_the_edit
    checked = Tydy::SteepCalls.check(@copy)
    env = checked.env
    buffer = RBS::Buffer.new(name: Pathname("dependency.rbs"), content: "use Box::state as saved\n")
    _, directives, declarations = RBS::Parser.parse_signature(buffer)
    env.add_source(RBS::Source::RBS.new(buffer, directives, declarations))
    before = Tydy::Calls.new(checked.json, env: env.resolve_type_names)
    source = Tydy::Source.new(@copy, before.ruby_paths)
    plan = Tydy::TypeAlias.new(before, source, name: "Box::state", to: "status")

    refute plan.ok?
    assert_includes plan.blockers.first.reason, "use directive names"
  end

  def test_an_unused_direct_import_cannot_start_referring_to_the_new_alias
    signature = "use Wrapper::status as saved\nclass Wrapper = Box\n"
    write("sig/imports.rbs", signature)
    assert_refused "an import would start referring"
    assert_equal signature, file("sig/imports.rbs")
  end

  def test_rename_follows_a_nested_namespace_through_a_module_alias
    write("sig/lib.rbs", "module Lib\n  module Nested\n    type packet = String\n  end\nend\nmodule Store = Lib\n")
    original = "use Store::Nested::packet as saved\ntype mail = [saved, Store::Nested::packet]\n"
    write("sig/imports.rbs", original)

    status, rows, = tydy("rename-type", "Lib::Nested::packet", "payload", "--write")

    assert_equal 0, status, rows.inspect
    assert_equal original.gsub("::packet", "::payload"), file("sig/imports.rbs")
  end

  def test_a_shadowed_import_through_a_namespace_alias_cannot_capture_the_new_name
    write("sig/lib.rbs", "module Lib\n  module Nested\n    type packet = String\n  end\nend\nmodule Store = Lib\n")
    original = "use Store::Nested::payload as saved\nuse Box::state as saved\ntype mail = saved\n"
    write("sig/imports.rbs", original)

    status, rows, = tydy("rename-type", "Lib::Nested::packet", "payload", "--write")

    assert_equal 1, status, rows.inspect
    assert_includes kind(rows, "blocker").first.fetch("reason"), "an import would start referring"
    assert_equal original, file("sig/imports.rbs")
  end

  def test_refuses_an_existing_declaration
    write("sig/taken.rbs", "type Box::status = String\n")
    assert_refused "already declared"
  end

  def test_a_type_comment_outside_the_checker_blocks_the_rename
    write("other.rb", "# @type var x: Box::state\nx = :open\n")
    assert_refused "type comment"
  end

  def test_unchecked_signatures_can_capture_the_new_name
    write("other.rbs", "class Box\n  type other = status\nend\n")
    assert_refused "unchecked"
  end

  def test_refuses_a_generated_reference
    write("sig/other.rbs", "# Generated by the shop\ntype current = Box::state\n")
    assert_refused "generated"
  end

  def test_refuses_a_published_alias
    write("shop.gemspec", "")
    assert_refused "publish"
  end

  def test_refuses_a_recursive_alias
    write("sig/box.rbs", "class Box\n  type state = Array[state]\nend\n")
    assert_refused "recursive"
  end

  def test_refuses_a_generic_alias
    write("sig/box.rbs", "class Box\n  type state[A] = Array[A]\nend\n")
    assert_refused "generic"
  end

  def test_refuses_multiple_targets_even_if_only_one_has_signatures
    write("Steepfile", original("Steepfile") + "target :other do\n  check 'other'\nend\n")
    assert_refused "one Steep target"
  end

  def test_a_lost_typing_after_the_write_restores_both_files
    write("sig/other.rbs", "type current = Box::state\n")
    paths = %w[sig/box.rbs sig/other.rbs]
    before = paths.map { file(_1) }
    write("Steepfile", <<~CODE)
      target :lib do
        signature "sig"
        check "lib" unless File.read(#{File.join(@copy, "sig/box.rbs").inspect}).include?("type status")
      end
    CODE
    status, lines, = tydy("rename-type", "Box::state", "status", "--write")
    assert_equal 3, status, lines.inspect
    assert_equal "not the same, put back", lines.last.dig("result", "verdict")
    assert_equal before, paths.map { file(_1) }
  end

  private

  def assert_refused(reason)
    before = file("sig/box.rbs")
    status, lines, = tydy("rename-type", "Box::state", "status", "--write")
    assert_equal 1, status, lines.inspect
    assert_includes kind(lines, "blocker").first.fetch("reason"), reason
    assert_equal before, file("sig/box.rbs")
  end

  def write(path, text)
    File.write(File.join(@copy, path), text)
  end

  def run_box
    out, error, status = Open3.capture3(RbConfig.ruby, File.join(@copy, "lib/box.rb"))
    assert status.success?, error
    out
  end
end
