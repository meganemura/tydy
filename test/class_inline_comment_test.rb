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

        # @rbs return: ("label Old" | :Old | Old)
        def typed_label = "label Old"

        def trailing = ("🍵"; nil) #: Old?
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
                       .sub('("label Old" | :Old | Old)', '("label Old" | :Old | New)')
                       .sub('("🍵"; nil) #: Old?', '("🍵"; nil) #: New?'), after
    assert_equal observations(before), observations(after)
    assert_equal "() -> ::New?", missing_type
    assert_includes method_type(:typed_label), '"label Old" | :Old | ::New'
    generate
    assert_equal "() -> ::New?", missing_type
    assert_includes method_type(:typed_label), '"label Old" | :Old | ::New'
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
