# frozen_string_literal: true

require "test_helper"

class ConstantLocationTest < Minitest::Test
  include FixtureProject

  SOURCE = <<~'CODE'
    class Parent
      MARKER =
        1
    end
    class Tray < Parent # 🍵
      def use(value) = value
      def value
        use(1)
      end
      def position = ::Parent.const_source_location(:MARKER, false)&.last || 0
    end
  CODE

  SIGNATURE = <<~RBS
    class Parent
      MARKER: Integer
    end
    class Tray < Parent
      def use: (Integer) -> Integer
      def value: () -> Integer
      def position: () -> Integer
    end
  RBS

  IDENTIFY = "cannot identify the declaration for const_source_location in lib/tray.rb"
  MOVES = "const_source_location in lib/tray.rb can observe a moved source line"

  def setup
    @copy = Dir.mktmpdir("tydy")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
    File.write(File.join(@copy, "sig/tray.rbs"), SIGNATURE)
  end

  def extract(source)
    File.binwrite(File.join(@copy, "lib/tray.rb"), source)
    tydy("extract-local", "lib/tray.rb:#{source.lines.index("    use(1)\n") + 1}", "1", "saved", "--write")
  end

  def replaced(source)
    source.sub("    use(1)", "    saved = 1\n    use(saved)")
  end

  def assert_refused(source, reason)
    status, rows, = extract(source)
    assert_equal 1, status, rows.inspect
    assert_empty kind(rows, "edit")
    assert_equal reason, kind(rows, "blocker").fetch(0)["reason"]
    assert_equal source, file("lib/tray.rb")
  end

  def test_accepts_a_stable_multiline_definition_and_the_inverse_edit
    status, rows, = extract(SOURCE)
    assert_equal 0, status, rows.inspect
    assert_equal replaced(SOURCE), file("lib/tray.rb")

    status, rows, = tydy("inline-local", "lib/tray.rb:8", "--write")
    assert_equal 0, status, rows.inspect
    assert_equal SOURCE, file("lib/tray.rb")
  end

  def test_accepts_the_same_file_spelled_with_a_leading_dot
    File.binwrite(File.join(@copy, "lib/tray.rb"), SOURCE)
    inventory = Tydy::Source.new(@copy, ["./lib/tray.rb"])
    assert_equal ["./lib/tray.rb"], inventory.ruby_paths_with("./lib/tray.rb")
    status, rows, = tydy("extract-local", "./lib/tray.rb:8", "1", "saved", "--write")

    assert_equal 0, status, rows.inspect
    assert_equal replaced(SOURCE), file("lib/tray.rb")
  end

  def test_accepts_when_a_different_owners_same_name_moves
    source = SOURCE.sub("  def position", "  MARKER = 2\n  def position")
    File.write(File.join(@copy, "sig/tray.rbs"), SIGNATURE.sub("class Tray < Parent\n", "class Tray < Parent\n  MARKER: Integer\n"))
    status, rows, = extract(source)
    assert_equal 0, status, rows.inspect
    assert_equal replaced(source), file("lib/tray.rb")
  end

  def test_refuses_when_the_queried_definition_moves_in_a_reopening
    source = SOURCE.sub("  MARKER =\n    1\n", "\n\n") + "class Parent\n  MARKER = 2\nend\n"
    assert_refused(source, MOVES)
    File.binwrite(File.join(@copy, "lib/tray.rb"), replaced(source))
    status, rows, = tydy("inline-local", "lib/tray.rb:8", "--write")
    assert_equal 1, status, rows.inspect
    assert_empty kind(rows, "edit")
    assert_equal MOVES, kind(rows, "blocker").fetch(0)["reason"]
    assert_equal replaced(source), file("lib/tray.rb")
  end

  def test_refuses_an_inherited_only_name_under_false
    assert_refused(SOURCE.sub("::Parent.const_source_location", "::Tray.const_source_location"), IDENTIFY)
  end

  def test_refuses_other_lookup_syntax
    { "dynamic" => MOVES, "lexical" => MOVES }.each do |mode, reason|
      source = case mode
      when "dynamic" then SOURCE.sub("false", "1 == 1")
      when "lexical" then SOURCE.sub("::Parent.const_source_location", "Parent.const_source_location")
      end
      assert_refused(source, reason)
    end
  end

  INHERITED = SOURCE.sub("::Parent.const_source_location(:MARKER, false)", "::Tray.const_source_location(:MARKER)")

  def test_accepts_inherited_lookup_from_the_direct_superclass_and_the_inverse_edit
    [INHERITED, INHERITED.sub("(:MARKER)", "(:MARKER, true)"),
     "module Shelf\n  include Comparable\nend\ninclude Comparable\n#{INHERITED}"].each do |source|
      status, rows, = extract(source)
      assert_equal 0, status, rows.inspect
      line = source.lines.index("    use(1)\n") + 1
      assert_equal replaced(source), file("lib/tray.rb")

      status, rows, = tydy("inline-local", "lib/tray.rb:#{line}", "--write")
      assert_equal 0, status, rows.inspect
      assert_equal source, file("lib/tray.rb")
    end
  end

  def test_refuses_when_the_inherited_definition_moves
    source = <<~'CODE'
      class Parent
        def use(value) = value
        def value
          use(1)
        end
        MARKER = 1
      end
      class Tray < Parent
        def position = ::Tray.const_source_location(:MARKER)&.last || 0
      end
    CODE
    File.write(File.join(@copy, "sig/tray.rbs"), <<~RBS)
      class Parent
        MARKER: Integer
        def use: (Integer) -> Integer
        def value: () -> Integer
      end
      class Tray < Parent
        def position: () -> Integer
      end
    RBS
    File.binwrite(File.join(@copy, "lib/tray.rb"), source)
    status, rows, = tydy("extract-local", "lib/tray.rb:4", "1", "saved", "--write")
    assert_equal 1, status, rows.inspect
    assert_equal MOVES, kind(rows, "blocker").fetch(0)["reason"]
    assert_equal source, file("lib/tray.rb")
  end

  # Each layout leaves CRuby a way to choose another declaration, or
  # makes the extractor guess the ancestry.
  def test_refuses_inherited_lookup_outside_the_one_step_fragment
    mixin = "module Mixin\n  MARKER = 1\nend\n"
    assert_refused(
      mixin + INHERITED.sub("class Parent\n", "class Parent\n  prepend Mixin\n"),
      "#{IDENTIFY} (const_get selects Mixin, const_source_location selects Parent)"
    )
    assert_refused(
      mixin + INHERITED.sub("class Tray < Parent # 🍵\n", "class Tray < Parent # 🍵\n  include Mixin\n"),
      "#{IDENTIFY} (const_get selects Mixin, const_source_location selects Mixin)"
    )
    [mixin + INHERITED + "Tray.include(Mixin)\n",
     mixin + INHERITED + "class Tray\n  include Mixin\nend\n",
     mixin + INHERITED + "class Shelf\n  def self.add(target) = target.include(Mixin)\nend\n",
     mixin + INHERITED + "class Shelf\n  def self.add = include(Mixin)\nend\n",
     INHERITED.sub("class Parent\n  MARKER =\n    1\nend\n", "") + "class Parent\n  MARKER = 1\nend\n",
     INHERITED + "class Parent\nend\n",
     INHERITED + "Tray.autoload(:MARKER, 'elsewhere')\n",
     INHERITED + "Object.send(:remove_const, :Tray)\n",
     INHERITED + "Parent = Class.new\n"].each do |source|
      assert_refused(source, IDENTIFY)
    end
  end

  def test_refuses_inherited_lookup_when_the_superclass_is_in_another_file
    File.write(File.join(@copy, "lib/definition.rb"), "class Parent\n  MARKER = 1\nend\n")
    child = INHERITED.sub("class Parent\n  MARKER =\n    1\nend\n", "\n\n\n\n")
    assert_refused(child, IDENTIFY)
    assert_refused(child + "require_relative 'definition'\n", IDENTIFY)
    assert_refused("require_relative 'definition' if true\n" + child, IDENTIFY)

    File.write(File.join(@copy, "lib/definition.rb"), "require_relative 'tray'\nclass Parent\n  MARKER = 1\nend\n")
    assert_refused("require_relative 'definition'\n" + child, IDENTIFY)
  end

  def test_accepts_inherited_lookup_when_superclass_is_required_relative_before_subclass
    File.write(File.join(@copy, "lib/definition.rb"), "class Parent\n  MARKER = 1\nend\n")
    child = "require_relative 'definition'\n" + INHERITED.sub("class Parent\n  MARKER =\n    1\nend\n", "")
    status, rows, = extract(child)
    assert_equal 0, status, rows.inspect
    line = child.lines.index("    use(1)\n") + 1
    assert_equal replaced(child), file("lib/tray.rb")

    status, rows, = tydy("inline-local", "lib/tray.rb:#{line}", "--write")
    assert_equal 0, status, rows.inspect
    assert_equal child, file("lib/tray.rb")

    mixin = "module Mixin\n  MARKER = 9\nend\n"
    assert_refused(
      mixin + child.sub("class Tray < Parent # 🍵\n", "class Tray < Parent # 🍵\n  include Mixin\n"),
      "#{IDENTIFY} (const_get selects Mixin, const_source_location selects Mixin)"
    )
  end

  def test_accepts_inherited_lookup_for_receivers_own_declaration_and_the_inverse_edit
    own = INHERITED.sub("class Tray < Parent # 🍵\n", "class Tray < Parent # 🍵\n  MARKER = 3\n")
    parent_moved = <<~'CODE'
      class Parent
        def use(value) = value
      end
      class Tray < Parent # 🍵
        MARKER = 3
        def position = ::Tray.const_source_location(:MARKER)&.last || 0
      end
      class Parent
        def value
          use(1)
        end
        MARKER = 1
      end
    CODE
    File.write(File.join(@copy, "sig/tray.rbs"), SIGNATURE.sub("class Tray < Parent\n", "class Tray < Parent\n  MARKER: Integer\n"))
    [own, own.sub("(:MARKER)", "(:MARKER, true)")].each do |source|
      status, rows, = extract(source)
      assert_equal 0, status, rows.inspect
      line = source.lines.index("    use(1)\n") + 1
      assert_equal replaced(source), file("lib/tray.rb")

      status, rows, = tydy("inline-local", "lib/tray.rb:#{line}", "--write")
      assert_equal 0, status, rows.inspect
      assert_equal source, file("lib/tray.rb")
    end

    File.write(File.join(@copy, "sig/tray.rbs"), <<~RBS)
      class Parent
        MARKER: Integer
        def use: (Integer) -> Integer
        def value: () -> Integer
      end
      class Tray < Parent
        MARKER: Integer
        def position: () -> Integer
      end
    RBS
    status, rows, = extract(parent_moved)
    assert_equal 0, status, rows.inspect
    line = parent_moved.lines.index("    use(1)\n") + 1
    assert_equal replaced(parent_moved), file("lib/tray.rb")

    status, rows, = tydy("inline-local", "lib/tray.rb:#{line}", "--write")
    assert_equal 0, status, rows.inspect
    assert_equal parent_moved, file("lib/tray.rb")
  end

  def test_refuses_receivers_own_declaration_when_it_moves_or_mixes_in_under_inherited_lookup
    File.write(File.join(@copy, "sig/tray.rbs"), SIGNATURE.sub("class Tray < Parent\n", "class Tray < Parent\n  MARKER: Integer\n"))
    own_moved = INHERITED.sub("  def position", "  MARKER = 3\n  def position")
    assert_refused(own_moved, MOVES)

    mixin = "module Mixin\n  MARKER = 9\nend\n"
    own = INHERITED.sub("class Tray < Parent # 🍵\n", "class Tray < Parent # 🍵\n  MARKER = 3\n")
    [mixin + own.sub("  MARKER = 3\n", "  include Mixin\n  MARKER = 3\n"),
     mixin + own.sub("  MARKER = 3\n", "  prepend Mixin\n  MARKER = 3\n"),
     own + "class Tray\nend\n",
     own.sub("  MARKER = 3\n", "  MARKER = 3\n  MARKER = 4\n")].each do |source|
      assert_refused(source, IDENTIFY)
    end
  end

  def test_accepts_multi_step_class_inheritance_and_the_inverse_edit
    source = INHERITED.sub("class Tray < Parent", "class Middle < Parent\nend\nclass Tray < Middle")
    File.write(File.join(@copy, "sig/tray.rbs"), SIGNATURE.sub("class Tray < Parent", "class Middle < Parent\nend\nclass Tray < Middle"))
    status, rows, = extract(source)
    assert_equal 0, status, rows.inspect
    line = source.lines.index("    use(1)\n") + 1
    assert_equal replaced(source), file("lib/tray.rb")

    status, rows, = tydy("inline-local", "lib/tray.rb:#{line}", "--write")
    assert_equal 0, status, rows.inspect
    assert_equal source, file("lib/tray.rb")

    mixin = "module Mixin\n  MARKER = 9\nend\n"
    [mixin + source.sub("class Middle < Parent\n", "class Middle < Parent\n  include Mixin\n"),
     mixin + source.sub("class Middle < Parent\n", "class Middle < Parent\n  prepend Mixin\n"),
     source + "class Middle\nend\n"].each do |bad|
      assert_refused(bad, IDENTIFY)
    end
  end

  def test_refuses_uncertain_definitions_from_other_project_files
    ["Parent.const_set(:MARKER, 2)\n", "Parent::MARKER = 2\n", "Parent::MARKER ||= 2\n",
     "class Parent; MARKER = 2 if ENV['CHANGE']; end\n", "class Parent; MARKER = 2; end\n",
     "Parent = Class.new\n", "class Parent; def self.const_source_location(*) = nil; end\n",
     "class Parent; class MARKER; end; end\n", "class Parent; module MARKER; end; end\n",
     "class Parent; def self.const_added(*) = nil; end\n", "Parent.send(:remove_const, :MARKER)\n",
     "Parent.autoload(:MARKER, 'elsewhere')\n", "Parent.class_eval('MARKER = 2')\n"].each do |other|
      File.write(File.join(@copy, "lib/other.rb"), other)
      assert_refused(SOURCE, IDENTIFY)
    end
  end

  def test_accepts_a_single_owner_definition_in_another_file
    source = SOURCE.sub("  MARKER =\n    1\n", "\n\n")
    File.write(File.join(@copy, "lib/definition.rb"), "class Parent\n  MARKER = 1\nend\n")
    status, rows, = extract(source)
    assert_equal 0, status, rows.inspect
    assert_equal replaced(source), file("lib/tray.rb")
  end

  def test_checks_the_edited_file_even_when_git_and_the_checker_exclude_it
    assert system("git", "init", "-q", chdir: @copy)
    File.write(File.join(@copy, ".gitignore"), "lib/tray.rb\n")
    File.write(File.join(@copy, "Steepfile"), "target :lib do\n  signature 'sig'\n  check 'lib/checked.rb'\nend\n")
    File.write(File.join(@copy, "lib/checked.rb"), "nil\n")
    source = SOURCE.sub("  MARKER =\n    1\n", "\n\n") + "class Parent\n  MARKER = 2\nend\n"

    assert_refused(source, MOVES)
  end

  def test_refuses_another_class_name_that_aliases_the_owner
    source = SOURCE + "Crate = Parent\nclass Crate\n  MARKER = 1\nend\n"
    assert_refused(source, IDENTIFY)
  end

  def test_accepts_nested_namespace_direct_and_inherited_lookup
    nested_rbs = <<~RBS
      module A
        class Base
          MARKER: Integer
        end
        class Sub < Base
          def use: (Integer) -> Integer
          def value: () -> Integer
          def position: () -> Integer
        end
      end
    RBS
    File.write(File.join(@copy, "sig/tray.rbs"), nested_rbs)
    nested_direct = <<~'CODE'
      module A
        class Base
          MARKER = 1
        end
        class Sub < Base
          def use(value) = value
          def value
            use(1)
          end
          def position = ::A::Base.const_source_location(:MARKER, false)&.last || 0
        end
      end
    CODE
    nested_inherited = nested_direct.sub("::A::Base.const_source_location(:MARKER, false)", "::A::Sub.const_source_location(:MARKER)")
    [nested_direct, nested_inherited].each do |src|
      File.binwrite(File.join(@copy, "lib/tray.rb"), src)
      line = src.lines.index("      use(1)\n") + 1
      status, rows, = tydy("extract-local", "lib/tray.rb:#{line}", "1", "saved", "--write")
      assert_equal 0, status, rows.inspect
      assert_equal src.sub("      use(1)", "      saved = 1\n      use(saved)"), file("lib/tray.rb")
    end
  end

  def test_refuses_nested_namespace_when_declaration_moves_or_lexically_shadowed
    nested_rbs = <<~RBS
      class B
        MARKER: Integer
      end
      module A
        class B
          MARKER: Integer
          def use: (Integer) -> Integer
          def value: () -> Integer
          def position: () -> Integer
        end
      end
    RBS
    File.write(File.join(@copy, "sig/tray.rbs"), nested_rbs)

    # Moved nested declaration under ::A::B.const_source_location(:MARKER, false)
    moved_nested = <<~'CODE'
      class B
        MARKER = 1
      end
      module A
        class B
          def use(value) = value
          def value
            use(1)
          end
          MARKER = 2
          def position = ::A::B.const_source_location(:MARKER, false)&.last || 0
        end
      end
    CODE
    File.binwrite(File.join(@copy, "lib/tray.rb"), moved_nested)
    line = moved_nested.lines.index("      use(1)\n") + 1
    status, rows, = tydy("extract-local", "lib/tray.rb:#{line}", "1", "saved", "--write")
    assert_equal 1, status, rows.inspect
    assert_equal MOVES, kind(rows, "blocker").fetch(0)["reason"]
    assert_equal moved_nested, file("lib/tray.rb")

    # Lexical receiver B.const_source_location(:MARKER) shadowed by outer namespace A::B
    lexical_shadow = moved_nested.sub("::A::B.const_source_location(:MARKER, false)", "B.const_source_location(:MARKER)")
    File.binwrite(File.join(@copy, "lib/tray.rb"), lexical_shadow)
    status, rows, = tydy("extract-local", "lib/tray.rb:#{line}", "1", "saved", "--write")
    assert_equal 1, status, rows.inspect
    assert_equal MOVES, kind(rows, "blocker").fetch(0)["reason"]
    assert_equal lexical_shadow, file("lib/tray.rb")
  end
end
