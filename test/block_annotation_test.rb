# frozen_string_literal: true

require "test_helper"

class BlockAnnotationTest < Minitest::Test
  include FixtureProject

  def setup
    @copy = Dir.mktmpdir("block-annotation")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
    File.write(File.join(@copy, "sig/items.rbs"), <<~RBS)
      class Basket
        def sizes: (Array[String]) -> Array[Integer]
        def run: [T] (String) { (String) -> T } -> T
        def size: () -> Integer
      end
    RBS
  end

  def check(source, expected, line: 4)
    File.write(File.join(@copy, "lib/items.rb"), source)
    status, rows, = tydy("block", "lib/items.rb:#{line}", "size", "--write")
    assert_equal 0, status, rows.inspect
    assert_equal expected, file("lib/items.rb")
  end

  def test_keeps_an_explicit_type_argument_on_the_selector_line
    source = <<~RUBY
      class Basket
        def sizes(names)
          names.map( # $ Integer
            &:size
          )
        end
      end
    RUBY
    check(source, source.sub("&:size", "").sub("    )", "    ) { _1.size }"))
  end

  def test_keeps_a_detached_type_argument_on_the_closing_line
    source = <<~RUBY
      class Basket
        def sizes(names)
          names.map(
            &:size
          ) # $ String
        end
      end
    RUBY
    expected = source.sub("&:size", "").sub("    )", "    ) {\n      _1.size\n    }")
    check(source, expected)
    check(source.gsub("\n", "\r\n"), expected.gsub("\n", "\r\n"))
  end

  def test_keeps_a_detached_comment_after_the_symbol_argument
    source = <<~RUBY
      class Basket
        def size
          run("tea",
            &:size # $ String
          )
        end
        def run(label)
          yield label
        end
      end
    RUBY
    check(source, source.sub("&:size", "").sub("    )", "    ) { _1.size }"))
  end

  def test_refuses_to_remove_a_comment_inside_the_symbol_argument
    source = <<~RUBY
      class Basket
        def sizes(names)
          names.map(& # keep this
            :size
          )
        end
      end
    RUBY
    File.write(File.join(@copy, "lib/items.rb"), source)

    status, rows, = tydy("block", "lib/items.rb:3", "size", "--write")

    assert_equal 1, status, rows.inspect
    assert_equal "the symbol argument contains a comment", kind(rows, "blocker").first.fetch("reason")
    assert_equal source, file("lib/items.rb")
  end

  def test_refuses_to_move_the_type_argument_of_another_call
    source = <<~RUBY
      class Basket
        def size
          run(
            label(), &:size) # $ String
        end
        def label = "tea"
        def run(text)
          yield text
        end
      end
    RUBY
    File.write(File.join(@copy, "lib/items.rb"), source)
    signature = file("sig/items.rbs").sub("  def size: () -> Integer", "  def size: () -> Integer\n  def label: [T] () -> String")
    File.write(File.join(@copy, "sig/items.rbs"), signature)

    status, rows, = tydy("block", "lib/items.rb:4", "size", "--write")

    assert_equal 1, status, rows.inspect
    assert_equal "an explicit type argument on the closing line may belong to another call", kind(rows, "blocker").first.fetch("reason")
    assert_equal source, file("lib/items.rb")
  end

  def test_refuses_symbol_proc_expansion_for_a_protected_method
    signature = <<~RBS
      class Basket
        def size: () -> Integer
        def sizes: () -> Array[Integer]
      end
    RBS
    File.write(File.join(@copy, "sig/items.rbs"), signature)
    ["protected def size = 3", "protected\n  def size = 3", "def size = 3\n  protected :size"].each do |declaration|
      source = <<~RUBY
        class Basket
          #{declaration}
          public
          def sizes = [self].map(&:size)
        end
      RUBY
      line = source.lines.index { _1.include?("map") }.to_i + 1
      File.write(File.join(@copy, "lib/items.rb"), source)

      status, rows, = tydy("block", "lib/items.rb:#{line}", "size", "--write")

      assert_equal 1, status, rows.inspect
      assert_match(/size can be protected/, kind(rows, "blocker").first.fetch("reason"))
      assert_equal source, file("lib/items.rb")
    end
  end

  def test_follows_protected_visibility_across_ruby_aliases
    source = <<~RUBY
      class Basket
        protected def original = 3
        public
        alias intermediate original
        alias_method :size, "intermediate"
        public :original
        def sizes = [self].map(&:size)
      end
    RUBY
    signature = <<~RBS
      class Basket
        def original: () -> Integer
        alias intermediate original
        alias size intermediate
        def sizes: () -> Array[Integer]
      end
    RBS
    File.write(File.join(@copy, "lib/items.rb"), source)
    File.write(File.join(@copy, "sig/items.rbs"), signature)

    status, rows, = tydy("block", "lib/items.rb:7", "size", "--write")

    assert_equal 1, status, rows.inspect
    assert_equal "size can be protected at lib/items.rb:2", kind(rows, "blocker").first.fetch("reason")
    assert_equal source, file("lib/items.rb")
  end

  def test_refuses_a_project_override_of_symbol_to_proc
    overrides = [
      "module Extras\n  Symbol.class_eval { def to_proc = ->(*) { 0 } }\nend",
      "module Extras\n  Object::Symbol.class_eval { def to_proc = ->(*) { 0 } }\nend",
      "class ::Symbol\n  def to_proc = ->(*) { 0 }\nend",
      "::Symbol.class_eval do\n  define_method(:to_proc) { ->(*) { 0 } }\nend",
      "class ::Symbol\n  def custom = ->(*) { 0 }\n  alias to_proc custom\nend",
      "class ::Symbol\n  undef to_proc\nend",
      "module Override\n  def to_proc = ->(*) { 0 }\nend\n::Symbol.prepend(Override)"
    ]
    overrides.each do |override|
      source = <<~RUBY
        #{override}
        class Basket
          def sizes(names)
            names.map(&:size)
          end
        end
      RUBY
      File.write(File.join(@copy, "lib/items.rb"), source)
      line = source.lines.index { _1.include?("map") }.to_i + 1
      status, rows, = tydy("block", "lib/items.rb:#{line}", "size", "--write")

      assert_equal 1, status, rows.inspect
      assert_match(/Symbol#to_proc may change/, kind(rows, "blocker").first.fetch("reason"))
      assert_equal source, file("lib/items.rb")
    end
  end

  def test_an_unrelated_symbol_extension_does_not_block_the_edit
    source = <<~RUBY
      ::Symbol.class_eval do
        def unrelated = true
      end

      class Basket
        def sizes(names)
          names.map(&:size)
        end
      end
    RUBY
    check(source, source.sub("map(&:size)", "map { _1.size }"), line: 7)
  end

end
