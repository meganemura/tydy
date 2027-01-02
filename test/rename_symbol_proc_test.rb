# frozen_string_literal: true

# A symbol proc can observe the spelling rather than dispatching the method.
require "test_helper"

class RenameSymbolProcTest < Minitest::Test
  include FixtureProject

  def setup
    @copy = Dir.mktmpdir("symbol-proc")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
    File.write(File.join(@copy, "lib/desk.rb"), <<~RUBY)
      class Shelf
        def title = "tea"
      end
      class Desk
        def read(items)
          items.map(&:title)
        end
      end
    RUBY
    File.write(File.join(@copy, "sig/desk.rbs"), <<~RBS)
      class Shelf
        def title: () -> String
      end
      class Desk
        def read: (Array[Shelf]) -> Array[String]
      end
    RBS
  end

  def test_a_string_passed_by_a_caller_can_change_before_dispatch
    source = file("lib/desk.rb").sub("items.map(&:title)") { '[read_field(items.fetch(0), "to_s")]' }
    source = source.sub("  def read(items)", <<~CODE + "  def read(items)")
      def read_field(item, key)
        key.replace("head" + "ing")
        item.public_send(key) rescue "missing"
      end
    CODE
    signature = file("sig/desk.rbs").sub("  def read:", "  def read_field: (Shelf, String) -> String\n  def read:")
    File.write(File.join(@copy, "lib/desk.rb"), source)
    File.write(File.join(@copy, "sig/desk.rbs"), signature)
    [[], ["--strict"]].each do |flags|
      status, rows, = tydy("rename", "Shelf#title", "heading", "--write", *flags)
      assert_equal 1, status, rows.inspect
      assert kind(rows, "blocker").any? { _1["reason"] == "public_send names a method at run time" }, rows.inspect
      assert_equal source, file("lib/desk.rb")
      assert_equal signature, file("sig/desk.rbs")
    end
  end

  def test_mutating_a_string_can_change_the_selector_without_rebinding_it
    original = file("lib/desk.rb")
    signature = file("sig/desk.rbs")
    [
      '["to_s"].map { |x| x.replace("head" + "ing"); s.public_send(x) rescue "missing" }',
      '{key: "to_s"}.map { |_, x| y = x; y.replace("title"); s.send(x) }',
      '["to_s"].map { |x| x.replace("title"); s.send("#{x}") }',
      'x = "to_s"; y = x; x.replace("heading"); [(s.send(y) rescue "missing")]',
      'x = "to_s"; y = x; y.replace("heading"); [(s.send(x) rescue "missing")]'
    ].each do |expr|
      source = original.sub("items.map(&:title)") { "s = items.fetch(0); #{expr}" }
      File.write(File.join(@copy, "lib/desk.rb"), source)
      [[], ["--strict"]].each do |flags|
        status, rows, = tydy("rename", "Shelf#title", "heading", "--write", *flags)
        assert_equal 1, status, [expr, rows].inspect
        assert kind(rows, "blocker").any? { _1["reason"].include?("names a method at run time") }, rows.inspect
        assert_equal source, file("lib/desk.rb")
        assert_equal signature, file("sig/desk.rbs")
      end
    end
  end

  def test_a_frozen_string_with_an_unrelated_spelling_stays_known
    source = "# frozen_string_literal: true\n" + file("lib/desk.rb").sub("items.map(&:title)") do
      '["to_s"].map { |x| items.fetch(0).public_send(x) }'
    end
    File.write(File.join(@copy, "lib/desk.rb"), source)
    status, rows, = tydy("rename", "Shelf#title", "heading", "--strict", "--write")
    assert_equal 0, status, rows.inspect
  end

  def test_dynamic_public_send_can_distinguish_a_private_method_from_a_missing_one
    original = file("lib/desk.rb").sub("def title", "private def title")
    signature = file("sig/desk.rbs").sub("def title:", "private def title:")
    File.write(File.join(@copy, "sig/desk.rbs"), signature)
    %w[title heading].each do |name|
      source = original.sub("items.map(&:title)") do
        "x = :#{name}; items.map { |s| s.public_send(x) rescue $!.message.include?('private').to_s }"
      end
      File.write(File.join(@copy, "lib/desk.rb"), source)
      [[], ["--strict"]].each do |flags|
        status, rows, = tydy("rename", "Shelf#title", "heading", "--write", *flags)
        assert_equal 1, status, rows.inspect
        assert kind(rows, "blocker").any? { _1["reason"] == "public_send names a method at run time" }, rows.inspect
        assert_equal source, file("lib/desk.rb")
        assert_equal signature, file("sig/desk.rbs")
      end
    end
  end

  def test_dispatch_after_a_write_to_a_captured_or_local_name
    original = file("lib/desk.rb")
    signature = file("sig/desk.rbs")
    [
      '%i[to_s].map { |x| 1.times { x = :heading }; s.public_send(x) rescue "missing" }',
      '%i[to_s].map { |x| 1.times { 1.times { x = :title } }; s.send(x) }',
      '%i[to_s].map { |x| 1.times { x, y = :heading, 1 }; s.send(x) rescue "missing" }',
      'x = :to_s; change = -> { x = :heading }; x = :to_s; [(change.call; s.public_send(x) rescue "missing")]',
      'x = :to_s; [(x = :heading; s.public_send(x) rescue "missing")]'
    ].each do |expr|
      source = original.sub("items.map(&:title)") { "s = items.fetch(0); #{expr}" }
      File.write(File.join(@copy, "lib/desk.rb"), source)
      [[], ["--strict"]].each do |flags|
        status, rows, = tydy("rename", "Shelf#title", "heading", "--write", *flags)
        assert_equal 1, status, [expr, rows].inspect
        assert kind(rows, "blocker").any? { _1["reason"].include?("names a method at run time") }, rows.inspect
        assert_equal source, file("lib/desk.rb")
        assert_equal signature, file("sig/desk.rbs")
      end
    end
  end

  def test_a_write_to_a_shadowing_parameter_does_not_replace_the_outer_name
    source = file("lib/desk.rb").sub("items.map(&:title)") do
      's = items.fetch(0); %i[to_s].map { |x| items.each { |x| x = :heading }; s.public_send(x) }'
    end
    File.write(File.join(@copy, "lib/desk.rb"), source)
    status, rows, = tydy("rename", "Shelf#title", "heading", "--strict", "--write")
    assert_equal 0, status, rows.inspect
  end

  def test_indirect_names_cannot_be_left_as_assumptions
    original = file("lib/desk.rb")
    signature = file("sig/desk.rbs")
    ["x, y = :title, 1; items.map(&x)", "items.map(&[:title][0])",
     "items.map(&{name: :title}.fetch(:name))",
     "s = items.fetch(0); %i[title].map { |n| s.public_send(n) }",
     "s = items.fetch(0); %i[heading].map { |n| s.public_send(n) }"].each do |expr|
      source = original.sub("items.map(&:title)") { expr }
      File.write(File.join(@copy, "lib/desk.rb"), source)
      status, rows, = tydy("rename", "Shelf#title", "heading", "--write")
      assert_equal 1, status, [expr, rows].inspect
      assert kind(rows, "blocker").any? { _1["reason"].match?(/block argument can pass|names a method at run time/) }, rows.inspect
      assert_equal source, file("lib/desk.rb")
      assert_equal signature, file("sig/desk.rbs")
    end
  end

  def test_a_local_can_supply_either_name_as_a_block
    original = file("lib/desk.rb")
    signature = file("sig/desk.rbs")
    ["x = :title", "x = :heading", "y = :title; x = y", "x = items.empty? ? :size : :title"].each do |assignment|
      source = original.sub("items.map(&:title)") { "#{assignment}; items.map(&x)" }
      File.write(File.join(@copy, "lib/desk.rb"), source)
      status, rows, = tydy("rename", "Shelf#title", "heading", "--write")
      assert_equal 1, status, rows.inspect
      assert kind(rows, "blocker").any? { _1["reason"].include?("the block argument can pass") }, rows.inspect
      assert_equal source, file("lib/desk.rb")
      assert_equal signature, file("sig/desk.rbs")
    end
  end

  def test_a_shadowed_local_does_not_supply_the_symbol
    source = file("lib/desk.rb").sub("items.map(&:title)") { "x = :to_s; items.each { |x| x = :title }; items.map(&x)" }
    File.write(File.join(@copy, "lib/desk.rb"), source)
    status, rows, = tydy("rename", "Shelf#title", "heading", "--write")
    assert_equal 0, status, rows.inspect
  end

  def test_multiline_symbol_on_an_untyped_receiver_needs_a_type_first
    source = file("lib/desk.rb").sub("items.map(&:title)", "items.map(\n      &:title\n    )")
    File.write(File.join(@copy, "lib/desk.rb"), source)
    File.write(File.join(@copy, "sig/desk.rbs"), file("sig/desk.rbs").sub("Array[Shelf]", "untyped"))
    status, rows, = tydy("rename", "Shelf#title", "heading", "--write")
    assert_equal 1, status, rows.inspect
    blocker = kind(rows, "blocker").find { _1["reason"].include?("&:title") }
    assert_equal 7, blocker.fetch("line")
    assert_includes blocker.fetch("fix"), "the call of map is untyped"
    refute_includes blocker.fetch("fix"), "tydy block"
    assert_equal source, file("lib/desk.rb")
  end

  def test_unknown_selector_needs_a_correction_first
    source = file("lib/desk.rb").sub("items.map", "items.collect_missing")
    File.write(File.join(@copy, "lib/desk.rb"), source)
    status, rows, = tydy("rename", "Shelf#title", "heading", "--write")
    assert_equal 1, status, rows.inspect
    blocker = kind(rows, "blocker").find { _1["reason"].include?("&:title") }
    assert_includes blocker.fetch("fix"), "fix that call", rows.inspect
    assert_equal source, file("lib/desk.rb")
  end

  def test_conversion_can_return_the_spelling
    source = file("lib/desk.rb")
    signature = file("sig/desk.rbs")
    [
      "class Symbol; def to_proc = ->(*) { to_s }; end",
      "AliasSymbol = Symbol; class AliasSymbol; def to_proc = ->(*) { to_s }; end",
      "sym = (::Symbol); sym.class_eval { def to_proc = ->(*) { to_s } }",
      "Symbol.__send__(:define_method, :to_proc) { ->(*) { to_s } }",
      "module Extras; refine Symbol do; def to_proc = ->(*) { to_s }; end; end; using Extras",
      "Symbol.class_eval { define_method(:to_proc) { ->(*) { to_s } } }",
      "class ::Symbol; def convert = ->(*) { to_s }; alias to_proc convert; end",
      "module Convert; def to_proc = ->(*) { to_s }; end; Symbol.prepend(Convert)"
    ].each do |override|
      File.write(File.join(@copy, "lib/override.rb"), override)
      status, rows, = tydy("rename", "Shelf#title", "heading", "--write", "--strict")
      assert_equal 1, status, rows.inspect
      assert_includes kind(rows, "blocker").map { _1["reason"] }, "Symbol#to_proc may change at lib/override.rb:1"
      assert_equal source, file("lib/desk.rb")
      assert_equal signature, file("sig/desk.rbs")
      assert_equal override, file("lib/override.rb")
    end
  end

  def test_an_unrelated_class_can_define_to_proc
    File.write(File.join(@copy, "lib/override.rb"), "class Convert; def to_proc = ->(*) { to_s }; end")
    status, rows, = tydy("rename", "Shelf#title", "heading", "--write", "--strict")
    assert_equal 0, status, rows.inspect
    assert_includes file("lib/desk.rb"), "map(&:heading)"
  end

  def test_a_missing_destination_can_start_answering_on_untyped_elements
    signature = file("sig/desk.rbs").sub("(Array[Shelf]) -> Array[String]", "(Array[untyped]) -> untyped")
    File.write(File.join(@copy, "sig/desk.rbs"), signature)
    original = file("lib/desk.rb")
    [":heading", "(:heading)", ':"hea\\x64ing"', "((:title))"].each do |symbol|
      source = original.sub("items.map(&:title)") { "items.map(&#{symbol})\n  rescue NoMethodError\n    []" }
      File.write(File.join(@copy, "lib/desk.rb"), source)
      status, rows, = tydy("rename", "Shelf#title", "heading", "--strict", "--write")
      assert_equal 1, status, rows.inspect
      assert kind(rows, "blocker").any? { _1["reason"].match?(/can start calling|grouped symbol/) }, rows.inspect
      assert_equal source, file("lib/desk.rb")
      assert_equal signature, file("sig/desk.rbs")
    end
  end
end
