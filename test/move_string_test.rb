# frozen_string_literal: true

# A move copies the assignment into a new source context. Check what
# Ruby would read there, including the mutability of the object.
require "test_helper"

class MoveStringTest < Minitest::Test
  include FixtureProject

  def setup
    @copy = Dir.mktmpdir("tydy")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
  end

  # Probe the literal in each class body, including the indentation
  # that the old line-oriented move would have emitted.
  def descriptor(header, literal)
    shop = Module.new
    shop.module_eval("#{header}class Shop\n  BASE = #{literal}\nend\n")
    value = shop::Shop::BASE
    [value.bytes, value.encoding.name, value.frozen?]
  end

  def run_move(from: "", to: "", literal: '"Tea"', refuse: true, same_file: false)
    files = {
      "lib/label.rb" => "#{from}class Label\n  BASE = #{literal}\n  def create\n    BASE\n  end\nend\n",
      "lib/item.rb" => "#{to}class Item\nend\n",
      "sig/label.rbs" => "class Label\n  BASE: String\n  def create: () -> String\nend\nclass Item\nend\n"
    }
    target = same_file ? "lib/label.rb" : "lib/item.rb"
    files[target] += files.delete("lib/item.rb") if same_file
    files.each { |path, text| File.write(File.join(@copy, path), text) }
    status, lines, = tydy("move-constant", "Label::BASE", "Item", "--write")
    if refuse
      refute_equal descriptor(from, literal), descriptor(to, literal.gsub(/\n +/, "\n  "))
      assert_equal 1, status, lines.inspect
      assert_empty kind(lines, "edit")
      files.each { |path, text| assert_equal text, file(path), path }
      blocker = kind(lines, "blocker").fetch(0)
      assert_equal "lib/item.rb", blocker.fetch("path")
      assert_includes blocker.fetch("reason"), "string"
      refute_empty blocker.fetch("fix")
    else
      assert_equal 0, status, lines.inspect
      assert_includes file(target), "BASE = #{literal}"
      assert_includes file("lib/label.rb"), "Item::BASE"
      if same_file
        assert_equal "the method runs only after ::Item::BASE is set", kind(lines, "assumption").fetch(0).fetch("reason")
      end
    end
  end

  def test_move_would_freeze_a_mutable_string
    run_move(to: "# frozen_string_literal: true\n")
  end

  def test_move_would_thaw_a_frozen_string
    run_move(from: "# frozen_string_literal: true\n", to: "# frozen_string_literal: false\n")
  end

  def test_ascii_bytes_can_have_different_encodings
    run_move(to: "# encoding: binary\n")
  end

  def test_reindentation_would_change_literal_contents
    run_move(literal: "\"Tea\n    cup\"")
  end

  def test_two_mutable_files_still_share_one_constant
    run_move(to: "# TODO enable frozen_string_literal: true\n", refuse: false)
  end

  def test_removal_and_rewritten_read_shift_the_insertion_in_one_file
    run_move(same_file: true, refuse: false)
  end

  def test_class_body_must_not_read_a_later_binding
    label = "class Label\n  BASE = \"Tea\"\n  COPY = BASE\nend\n"
    item = "class Item\nend\n"
    sig = "class Label\n  BASE: String\n  COPY: String\nend\nclass Item\nend\n"
    File.write(File.join(@copy, "sig/shop.rbs"), sig)
    path = File.join(@copy, "lib/shop.rb")
    File.write(path, label + item)
    assert_equal "Tea", Module.new.module_eval(label + item + "Label::COPY")
    assert_raises(NameError) do
      Module.new.module_eval("class Label\n  COPY = Item::BASE\nend\nclass Item\n  BASE = \"Tea\"\nend\n")
    end

    status, lines, = tydy("move-constant", "Label::BASE", "Item", "--write")
    assert_equal 1, status, lines.inspect
    assert_empty kind(lines, "edit")
    assert_includes kind(lines, "blocker").first.fetch("reason"), "before ::Item::BASE is set"
    assert_equal label + item, file("lib/shop.rb")
    assert_equal sig, file("sig/shop.rbs")

    File.write(path, item + label)
    status, lines, = tydy("move-constant", "Label::BASE", "Item", "--write")
    assert_equal 0, status, lines.inspect
    assert_empty kind(lines, "assumption")
    assert_includes file("lib/shop.rb"), "COPY = Item::BASE"
    assert_equal "Tea", Module.new.module_eval(file("lib/shop.rb") + "Label::COPY")
  end

  def test_two_frozen_files_can_still_move_the_literal
    header = "# frozen_string_literal: true\n"
    run_move(from: header, to: "#!/usr/bin/env ruby\n#{header}", refuse: false)
  end
end
