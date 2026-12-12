# frozen_string_literal: true

require "open3"
require "test_helper"

class ClassInlineCommentTest < Minitest::Test
  include FixtureProject

  def setup
    @copy = Dir.mktmpdir("class-inline-comment")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
  end

  def test_class_rename_changes_annotations_in_actual_comments
    before = <<~'RUBY'
      # rbs_inline: enabled
      class Old
        class Tag
        end
      end

      class Client
        # Example output #: Old
        def label = "注文 #: Old"

        def note
          <<~TEXT
            # @rbs return: Old?
          TEXT
        end

        # @rbs return: Old?
        def missing = nil

        # @rbs return: ({ Old: Integer } | "label Old" | :Old | Old)
        def typed_label = "label Old"

        # @rbs return: Old::Tag?
        def nested = nil

        def trailing = ("🍵"; nil) #: ({ Old: Integer } | Old)?
      end
    RUBY
    File.write(File.join(@copy, "lib/items.rb"), before)
    generate
    assert_equal "() -> ::Old?", missing_type

    status, lines, = tydy("class", "Old", "New", "--write")

    assert_equal 0, status, lines.inspect
    after = file("lib/items.rb")
    assert_equal before.sub("class Old", "class New")
                       .sub("# @rbs return: Old?\n  def missing", "# @rbs return: New?\n  def missing")
                       .sub(' | :Old | Old)', ' | :Old | New)')
                       .sub("# @rbs return: Old::Tag?", "# @rbs return: New::Tag?")
                       .sub('("🍵"; nil) #: ({ Old: Integer } | Old)?', '("🍵"; nil) #: ({ Old: Integer } | New)?'), after
    assert_equal observations(before), observations(after)
    assert_equal "() -> ::New?", missing_type
    assert_includes method_type(:typed_label), '"label Old" | :Old | ::New'
    assert_includes method_type(:typed_label), "{ Old: ::Integer }"
    assert_equal "() -> ::New::Tag?", method_type(:nested)
    generate
    assert_equal "() -> ::New?", missing_type
    assert_includes method_type(:typed_label), '"label Old" | :Old | ::New'
    assert_includes method_type(:typed_label), "{ Old: ::Integer }"
    assert_equal "() -> ::New::Tag?", method_type(:nested)
  end

  def test_class_deletion_allows_a_same_named_record_key_and_type_variable
    before = <<~RUBY
      # rbs_inline: enabled
      class Old
      end

      class Client
        # @rbs return: { Old: Integer }?
        def value = nil

        #: [Old] (Old) -> Old
        def identity(value) = value
      end
    RUBY
    File.write(File.join(@copy, "lib/items.rb"), before)
    generate

    status, lines, = tydy("delete-class", "Old", "--write")

    assert_equal 0, status, lines.inspect
    assert_equal before.sub("class Old\nend\n", ""), file("lib/items.rb")
    generate
    assert_includes method_type(:value), "{ Old: ::Integer }"
    assert_equal "[Old] (Old) -> Old", method_type(:identity)
  end

  def test_generated_signature_preserves_wildcard_and_namespace_alias_references
    before = <<~RUBY
      # rbs_inline: enabled
      # @rbs use Lib as L,
      #   Lib::*

      module Lib
        class Old
          class Tag
          end
        end
      end

      class Old
      end

      class Client
        # @rbs return: Old?
        def value = nil

        # @rbs return:
        #   L::Old::Tag?
        def nested = nil

        # @rbs return: ::Old?
        def root = nil
      end
    RUBY
    File.write(File.join(@copy, "lib/items.rb"), before)
    generate
    assert_equal "() -> ::Lib::Old?", method_type(:value)
    assert_equal "() -> ::Lib::Old::Tag?", method_type(:nested)
    assert_equal "() -> ::Old?", method_type(:root)

    status, lines, = tydy("class", "Lib::Old", "New", "--write")

    assert_equal 0, status, lines.inspect
    assert_equal before.sub("  class Old", "  class New")
                       .sub("return: Old?", "return: ::Lib::New?")
                       .sub("L::Old::Tag?", "::Lib::New::Tag?"), file("lib/items.rb")
    2.times do |pass|
      generate unless pass.zero?
      assert_equal "() -> ::Lib::New?", method_type(:value)
      assert_equal "() -> ::Lib::New::Tag?", method_type(:nested)
      assert_equal "() -> ::Old?", method_type(:root)
    end
  end

  def test_regeneration_keeps_an_explicit_alias_of_the_target
    before = <<~RUBY
      # rbs_inline: enabled
      # @rbs use Lib as L,
      #   Lib::Old as Item

      module Lib
        class Old
        end
      end

      class Client
        # @rbs return: Item?
        def value = nil
      end
    RUBY
    File.write(File.join(@copy, "lib/items.rb"), before)
    generate
    assert_equal "() -> ::Lib::Old?", method_type(:value)

    status, lines, = tydy("class", "Lib::Old", "New", "--write")

    assert_equal 0, status, lines.inspect
    assert_equal before.sub("Lib::Old as Item", "::Lib::New as Item").sub("class Old", "class New"), file("lib/items.rb")
    assert_equal "() -> ::Lib::New?", method_type(:value)
    generate
    assert_equal "() -> ::Lib::New?", method_type(:value)
  end

  private

  def generate
    out, status = Open3.capture2e(Gem.ruby, Gem.bin_path("rbs-inline", "rbs-inline"), "--output=sig", "lib", chdir: @copy)
    assert status.success?, out
  end

  def observations(code)
    container = Module.new
    container.module_eval(code)
    client = container.const_get(:Client, false).new
    [client.label, client.note, client.missing, client.typed_label, client.trailing]
  end

  def missing_type
    method_type(:missing)
  end

  def method_type(name)
    loader = RBS::EnvironmentLoader.new
    loader.add(path: Pathname(File.join(@copy, "sig")))
    env = RBS::Environment.from_loader(loader).resolve_type_names
    builder = RBS::DefinitionBuilder.new(env:)
    builder.build_instance(RBS::TypeName.parse("::Client")).methods.fetch(name).method_types.fetch(0).to_s
  end
end
