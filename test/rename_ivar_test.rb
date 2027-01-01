# frozen_string_literal: true

require_relative "test_helper"

class RenameIvarTest < Minitest::Test
  include FixtureProject

  ARGS = %w[rename-ivar Box @title @caption].freeze
  RUBY_TEXT = <<~'CODE'
    class Box
      # @title stays in this comment.
      @title = "class"
      def self.title = @title

      def initialize(title)
        @title = title
      end

      def title
        @title
      end
    end

    class Label
      def title = @title
    end
  CODE
  SIGNATURE = <<~RBS
    # A café
    class Box
      self.@title: String
      @title: String
      def self.title: () -> String
      def initialize: (String) -> void
      def title: () -> String
    end
    class Label
      @title: String
      def title: () -> String
    end
  RBS

  def setup
    tydy(fixture: "interface")
    save("lib/box.rb", RUBY_TEXT)
    save("sig/box.rbs", SIGNATURE)
  end

  def test_a_spaced_absolute_path_reopens_the_same_owner
    save("lib/previous.rb", "class :: Box; def previous = defined?(@title); end\n")
    status, lines, = tydy(*ARGS, "--write")
    assert_equal 1, status, lines.inspect
    unchanged
  end

  def test_an_object_qualified_name_reopens_the_top_level_owner
    save("lib/previous.rb", "class ::Object::Box; def previous = defined?(@title); end\n")
    status, lines, = tydy(*ARGS, "--write")
    assert_equal 1, status, lines.inspect
    unchanged
  end

  def test_a_spaced_superclass_inherits_the_renamed_variable
    save("lib/previous.rb", "class Child < :: Box; def previous = defined?(@title); end\n")
    status, lines, = tydy(*ARGS, "--write")
    assert_equal 1, status, lines.inspect
    unchanged
  end

  def test_preserves_public_methods_comments_and_other_owners
    status, lines, = tydy(*ARGS)
    assert_equal 0, status, lines.inspect
    assert_equal "possible", lines.last.dig("result", "verdict")
    assert_includes kind(lines, "assumption").first.fetch("reason"), "outside code"
    unchanged
    before = run_box
    status, lines, = tydy(*ARGS, "--write")
    assert_equal 0, status, lines.inspect
    assert_equal "checked", lines.last.dig("result", "proof")
    assert_equal RUBY_TEXT.sub("@title = title", "@caption = title").sub("    @title\n", "    @caption\n"), file("lib/box.rb")
    assert_equal SIGNATURE.sub("  @title:", "  @caption:"), file("sig/box.rbs")
    assert_equal before, run_box
    assert_equal ["class", "tea"], before
  end

  def test_reopening_with_compound_and_multiple_assignment_and_interpolation
    text = <<~'CODE'
      class Box
        def change
          @title, unused = @title, "spare"
          @title ||= "tea"
          @title &&= @title
          @title += "!"
          "#{@title} #@title"
        end
      end
    CODE
    save("lib/change.rb", text)
    save("sig/change.rbs", "class Box\n  def change: () -> String\nend\n")
    status, lines, = tydy(*ARGS, "--write")
    assert_equal 0, status, lines.inspect
    assert_equal text.gsub("@title", "@caption"), file("lib/change.rb")
    scope = Module.new
    scope.module_eval(file("lib/box.rb"))
    scope.module_eval(file("lib/change.rb"))
    assert_equal "tea! tea!", scope.const_get(:Box).new("tea").change
  end

  def test_order_and_exceptions_in_the_assignment
    save("lib/change.rb", <<~'CODE')
      class Box
        def change(values)
          @title += values.shift || raise("empty")
        end
      end
    CODE
    save("sig/change.rbs", "class Box\n  def change: (Array[String]) -> String\nend\n")
    exercise = lambda do
      scope = Module.new
      scope.module_eval(file("lib/box.rb"))
      scope.module_eval(file("lib/change.rb"))
      box = scope.const_get(:Box).new("tea")
      values = ["!"]
      box.change(values)
      error = assert_raises(RuntimeError) { box.change(values) }
      [box.title, values, error.message]
    end
    before = exercise.call
    assert_equal ["tea!", [], "empty"], before
    status, lines, = tydy(*ARGS, "--write")
    assert_equal 0, status, lines.inspect
    assert_equal before, exercise.call
  end

  def test_a_conditional_alias_can_reopen_the_same_owner
    save("lib/alias.rb", "Crate ||= :: Box\nclass Crate; def previous = defined?(@title); end\n")
    refused("alias")
  end

  def test_a_parallel_alias_can_reopen_the_same_owner
    save("lib/alias.rb", "Crate, Other = :: Box, Object\nclass Crate; def previous = defined?(@title); end\n")
    refused("alias")
  end

  def test_a_spaced_class_alias_can_reopen_the_same_owner
    save("lib/alias.rb", "Crate = :: Box\nclass Crate; def previous = defined?(@title); end\n")
    refused("alias")
  end

  def test_a_class_alias_can_reopen_the_same_owner
    save("lib/alias.rb", "Crate = Box\nclass Crate\n  def also = @title\nend\n")
    refused("alias")
  end

  def test_rbs_subclass_has_the_new_name
    save("sig/crate.rbs", "class Crate < Box\n  @caption: String\nend\n")
    refused("Crate")
  end

  def test_implicit_rbs_accessor
    save("sig/more.rbs", "class Box\n  attr_reader caption: String\nend\n")
    refused("attribute")
  end

  def test_checked_and_unchecked_reopenings
    save("lib/more.rb", "class Box\n  def caption = @caption\nend\n")
    refused("already uses")
    save("outside.rb", "class Box\n  def read = @title\nend\n")
    refused("unchecked")
  end

  def test_accessors_reflection_and_persistence
    save("lib/more.rb", <<~'CODE')
      class Box
        attr_writer :title
        def copy(key)
          instance_variable_set(key, instance_variable_get(key))
          instance_eval { @title }
          Marshal.dump(self)
        end
      end
      [:@title, "@caption"]
    CODE
    lines = refused("attr_writer")
    reasons = kind(lines, "blocker").map { _1.fetch("reason") }
    %w[instance_variable_set instance_variable_get instance_eval persist].each { |word| assert reasons.any? { _1.include?(word) } }
    assert_equal 2, reasons.count { _1.include?("literal") }
  end

  def test_allows_unrelated_yaml_safe_load_prepend_and_named_ivar_set
    save("lib/palette.rb", <<~'CODE')
      module Tint
      end

      class Palette
        def color
          YAML.safe_load("blue")
        end

        def fill
          instance_variable_set(:@tone, 4)
        end
      end

      Palette.prepend(Tint)
    CODE
    save("sig/palette.rbs", <<~RBS)
      module Tint
      end
      class Palette
        def color: () -> untyped
        def fill: () -> Integer
      end
    RBS
    save("Steepfile", "target :app do\n  library \"yaml\"\n  check \"lib\"\n  signature \"sig\"\nend\n")
    status, lines, = tydy(*ARGS, "--write")
    assert_equal 0, status, lines.inspect
    assert_equal "checked", lines.last.dig("result", "proof")
    assert_includes file("lib/box.rb"), "@caption = title"
    assert_includes file("sig/box.rbs"), "  @caption: String"
  end

  def test_refuses_yaml_safe_load_permitting_target_class_and_target_prepend
    save("lib/palette.rb", <<~'CODE')
      module Tint
      end

      class Palette
        def color(text)
          YAML.safe_load(text, permitted_classes: [Box])
        end
      end

      Box.prepend(Tint)
      Object.prepend(Tint)
    CODE
    save("sig/palette.rbs", <<~RBS)
      module Tint
      end
      class Palette
        def color: (String) -> untyped
      end
    RBS
    save("Steepfile", "target :app do\n  library \"yaml\"\n  check \"lib\"\n  signature \"sig\"\nend\n")
    lines = refused("safe_load may persist instance state")
    reasons = kind(lines, "blocker").map { _1.fetch("reason") }
    assert_equal 2, reasons.count { _1 == "prepend may share instance state" }
  end

  def test_generated_declaration
    text = "# Generated from another file\n" + SIGNATURE
    save("sig/box.rbs", text)
    status, lines, = tydy(*ARGS, "--write")
    assert_equal 1, status
    assert_includes kind(lines, "blocker").first.fetch("reason"), "generated"
    assert_equal text, file("sig/box.rbs")
    assert_equal RUBY_TEXT, file("lib/box.rb")
  end

  def test_rolls_back_a_missing_read_even_when_calls_are_identical
    calls, plan = prepare
    # A literal String also satisfies the return type of Box#title.
    plan.edits.map! { |e| e.why == "read" ? e.with(text: '"tea"') : e }
    before = plan.write
    assert_empty calls.differences(Tydy::SteepCalls.check(@copy), [])
    before.each { |path, text| save(path, text) }
    status = Tydy::CLI.new(StringIO.new, StringIO.new).send(:written, plan, {}, calls,
      { write: true, root: @copy, checker: ["steep"] }, ARGS.join(" "))
    assert_equal 3, status
    unchanged
  end

  def test_reparsed_type_must_match_even_with_no_calls_to_the_accessor
    calls, plan = prepare
    plan.write
    save("sig/box.rbs", file("sig/box.rbs").sub("@caption: String", "@caption: untyped"))
    after = Tydy::SteepCalls.check(@copy)
    assert_empty calls.differences(after, [])
    refute_empty plan.differences(after)
  end

  private

  def run_box
    scope = Module.new
    scope.module_eval(file("lib/box.rb"))
    box = scope.const_get(:Box)
    [box.title, box.new("tea").title]
  end

  def prepare
    calls = Tydy::SteepCalls.check(@copy)
    plan = Tydy::RenameIvar.new(calls, Tydy::Source.new(@copy, calls.ruby_paths), Tydy::Hierarchy.load(calls, @copy),
                                owner: "Box", old: "@title", new: "@caption")
    assert plan.ok?, plan.blockers.inspect
    [calls, plan]
  end

  def save(path, text)
    File.write(File.join(@copy, path), text)
  end

  def unchanged
    assert_equal RUBY_TEXT, file("lib/box.rb")
    assert_equal SIGNATURE, file("sig/box.rbs")
  end

  def refused(reason)
    status, lines, = tydy(*ARGS, "--write")
    assert_equal 1, status, lines.inspect
    assert kind(lines, "blocker").any? { _1.fetch("reason").include?(reason) }, lines.inspect
    unchanged
    lines
  end
end
