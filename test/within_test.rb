# frozen_string_literal: true

require "test_helper"
require "digest"

# A rename through calls with no type where the generator of the templates
# folder names the classes of every object they can stand on.
class WithinTest < Minitest::Test
  include FixtureProject

  WORD = "no library puts an object of another class in Leaf#content"
  RUBY = <<~RUBY
    class Sheet
      def title = "sheet"
    end
    class Page < Sheet
    end
    class Section < Sheet
      def title = "section"
    end
    class Picture
    end
    class Note
      def title = "note"
    end
    class Leaf
      def show(content)
        content.title
      end
    end
  RUBY
  SIG = <<~RBS
    class Sheet
      def title: () -> String
    end
    class Page < Sheet
    end
    class Section < Sheet
      def title: () -> String
    end
    class Picture
    end
    class Note
      def title: () -> String
    end
    class Leaf
      def show: (untyped content) -> untyped
    end
  RBS

  def setup
    @folder = Dir.mktmpdir("tydy-within")
  end

  def teardown
    super
    FileUtils.rm_rf(@folder)
  end

  def rename(*options, target: "Sheet#title", classes: %w[::Page ::Section ::Picture], ruby: "", sig: "", at: [[16, 4]])
    FileUtils.rm_rf(@copy) if @copy
    @copy = nil
    root = copy("apart")
    FileUtils.rm_rf([File.join(root, "lib"), File.join(root, "sig")])
    { "lib/leaf.rb" => RUBY + ruby, "sig/leaf.rbs" => SIG + sig }.each do |path, text|
      FileUtils.mkdir_p(File.dirname(File.join(root, path)))
      File.write(File.join(root, path), text)
    end
    read = { "lib/leaf.rb" => Digest::SHA256.file(File.join(root, "lib/leaf.rb")).hexdigest }
    row = { classes: classes, assumes: WORD, calls: { title: { "lib/leaf.rb" => at } } }
    File.write(File.join(@folder, "templates.json"), JSON.generate({ version: 1, templates: [], apart: { read: read, rows: [], within: [row] } }))
    File.write(File.join(@folder, "calls.json"), JSON.generate({ version: 1, files: [] }))
    tydy("rename", target, "label", "--templates", @folder, *options, fixture: "apart")
  end

  def reasons(lines, kind = "blocker") = kind(lines, kind).map { _1["reason"] }.uniq

  def assert_refused(reason, **)
    status, lines, = rename("--write", **)
    assert_equal 1, status, lines.inspect
    assert reasons(lines).any? { _1.include?(reason) }, lines.inspect
    assert_includes file("lib/leaf.rb"), "content.title"
  end

  def test_renames_the_call_and_says_what_that_takes_for_granted
    status, lines, = rename("--write")

    assert_equal 0, status, lines.inspect
    assert_equal %w[written checked], kind(lines, "result").first.values_at("verdict", "proof")
    assert_equal ["#{WORD}, so the call reaches ::Section#title or ::Sheet#title"], reasons(lines, "assumption")
    assert_includes file("lib/leaf.rb"), "content.label"
    assert_includes file("lib/leaf.rb"), "class Note\n  def title"
  end

  def test_leaves_the_call_where_no_class_has_the_method_and_says_so
    status, lines, = rename("--write", target: "Note#title")

    assert_equal 0, status, lines.inspect
    assert_equal ["#{WORD}, so the call reaches ::Section#title or ::Sheet#title"], reasons(lines, "assumption")
    assert_includes file("lib/leaf.rb"), "content.title"
  end

  def test_strict_refuses_both
    ["Sheet#title", "Note#title"].each do |target|
      status, lines, = rename("--strict", target: target)
      assert_equal 1, status
      assert_includes reasons(lines), "#{WORD}, so the call reaches ::Section#title or ::Sheet#title"
    end
  end

  def test_a_call_that_is_not_listed_refuses
    assert_refused("the receiver is untyped", at: [[16, 5]])
    assert_refused("the receiver is untyped", classes: %w[::Picture])
    assert_refused("the receiver is untyped", classes: %w[::Page ::Unknown])
    assert_refused("the receiver is untyped", classes: %w[::Page ::Titled], sig: "module Titled\nend\n", ruby: "module Titled\nend\n")
  end

  def test_two_calls_of_the_name_at_one_place_refuse
    assert_refused("the receiver is untyped", ruby: "class Leaf\n  def twice(content)\n    content.title.title\n  end\nend\n", at: [[16, 4], [21, 4]])
  end

  def test_a_typed_call_of_the_name_beside_it_keeps_its_own
    status, lines, = rename("--write", ruby: "class Leaf\n  def both(content)\n    Note.new.title + content.title\n  end\nend\n", at: [[16, 4], [21, 21]])
    assert_equal 0, status, lines.inspect
    assert_includes file("lib/leaf.rb"), "Note.new.title + content.label"
  end

  def test_a_class_with_a_method_of_its_own_refuses
    assert_refused("the call stands on an object of ::Note or ::Page, and reaches ::Sheet#title and also ::Note#title", classes: %w[::Page ::Note])
  end

  def test_a_class_without_the_method_that_may_answer_either_name_refuses
    opened = ->(body) { { ruby: "class Picture\n  #{body}\nend\n" } }
    assert_refused("gives it a method title that no RBS declares", **opened.("def title = 1"))
    assert_refused("::Picture may stand at the call, has no method title, and answers label", **opened.("def label = 1"))
    assert_refused("::Picture may stand at the call, has no method title, and may answer it in its method_missing", **opened.("def method_missing(name) = name.to_s"))
    assert_refused("gives one object a label of its own", ruby: "one = Picture.new\ndef one.label = 1\n")
    assert_refused("gives one object a title of its own", ruby: "one = Picture.new\ndef one.title = 1\n")
    assert_refused("::Low may inherit from ::Picture but is missing from its RBS descendants", ruby: "class Low < Picture\n  def label = 1\nend\n")
    assert_refused("::Drawing may stand at the call, has no method title, and answers label", ruby: "class Drawing < Picture\n  def label = 1\nend\n", sig: "class Drawing < Picture\n  def label: () -> Integer\nend\n")
  end

  # Ways to give Picture a name that neither its RBS nor a def in its body
  # shows: the call raised on a picture before, and would answer now.
  def test_a_name_that_code_gives_the_class_in_another_way_refuses
    extra = "module Extra\n  def label = \"x\"\nend\n"
    extra_sig = "module Extra\n  def label: () -> String\nend\n"
    mixed = "::Extra has a method label, and this may put it on an object that the RBS does not say has it"
    ["Picture.include(Extra)", "Picture.send(:include, Extra)", "Picture.new.singleton_class.include(Extra)", "[Extra].each { |one| Picture.include(one) }", "class Picture\n  include Extra\nend",
     "class << Picture.new\n  include Extra\nend", "Picture.include(Object.const_get(:Extra))"].each do |line|
      assert_refused(mixed, ruby: "#{extra}#{line}\n", sig: extra_sig)
      assert_refused(mixed, ruby: "#{extra}#{line}\n")
    end
    assert_refused("::Outer has a method label", ruby: "#{extra}module Outer\n  include Extra\nend\nPicture.include(Outer)\n", sig: "#{extra_sig}module Outer\n  include Extra\nend\n")
    assert_refused("::Ghost has a method method_missing", ruby: "module Ghost\n  def method_missing(name, *) = name.to_s\nend\nPicture.include(Ghost)\n")
    ["Picture.define_method(:label) { 1 }", "%w[label].each { |n| Picture.define_method(n) { 1 } }", "Picture.send(:attr_reader, :label)", "Picture.class_eval(\"def label = 1\")",
     "Picture.define_method(:method_missing) { |name, *| name }", "Picture.new.singleton_class.alias_method(:label, :to_s)", "def give(one) = one.define_method(:label) { 1 }"].each do |line|
      assert_refused("may give a class or an object the method", ruby: "#{line}\n")
    end
    wrap = ->(body) { "module Wrap\n  def self.included(base) = base.#{body}\nend\nclass Picture\n  include Wrap\nend\n" }
    wrapped = "module Wrap\n  def self.included: (Class base) -> untyped\nend\nclass Picture\n  include Wrap\nend\n"
    ["define_method(:label) { 1 }", "send(:attr_accessor, :label)", "attr_reader(:label)", "class_eval(\"def label = 1\")"].each do |body|
      assert_refused("may give a class or an object the method label", ruby: wrap.(body), sig: wrapped)
      assert_refused("may give a class or an object the method label", ruby: wrap.(body))
    end
    ["class_eval { def label = 1 }", "class_exec { def label = 1 }", "self.class_eval { def label = 1 }"].each do |body|
      assert_refused("may give a class or an object the method label", ruby: "class Picture\n  def self.mark\n    #{body}\n  end\n  mark\nend\n")
      assert_refused("may give a class or an object the method label", ruby: "module Marked\n  def mark\n    #{body}\n  end\nend\nclass Picture\n  extend Marked\n  mark\nend\n")
    end
    both = "class Note\n  include Marked\nend\nclass Picture\n  include Marked\nend\n"
    ["base.class_eval { def label = 1 }", "base.define_method(:label) { 1 }"].each do |body|
      assert_refused("may give a class or an object the method label", ruby: "module Marked\n  def self.included(base)\n    #{body}\n  end\nend\n#{both}", sig: "module Marked\nend\n#{both.sub("  include Marked\n", "  include Marked\n  def label: () -> Integer\n")}")
    end
    ["eval(\"class Picture; def label = 1; end\")", "eval(\"Picture.define_method(:label) { 1 }\")", "binding.eval(\"class Picture; def label = 1; end\")", "Note.class_eval(\"Picture.define_method(:label) { 1 }\")",
     "RubyVM::InstructionSequence.compile(\"class Picture; def label = 1; end\").eval", "Picture.method(:define_method).call(:label) { 1 }"].each do |line|
      assert_refused("may give a class or an object the method label", ruby: "#{line}\n")
    end
    assert_refused("may give a class or an object the method label", ruby: "class Picture\n  extend Forwardable\n  def_delegator :me, :name, :label\nend\n")
    assert_refused("may give a class or an object the method label", ruby: "module Macro\n  def gives(n) = class_eval(\"def \#{n} = 1\")\nend\nclass Picture\n  extend Macro\n  gives :label\nend\n")
    assert_refused("def label is written in ::Alias", ruby: "Alias = Picture\nclass Alias\n  def label = 1\nend\n")
  end

  def test_a_name_made_at_run_time_on_a_class_that_no_text_shows_is_an_assumption
    macros = ["define_method(n) { 1 }", "attr_accessor(n)", "send(:define_method, n) { 1 }", "alias_method(n, :to_s)", "[n].each { |one| define_method(one) { 1 } }"].flat_map do |body|
      ["module Macro\n  def gives(n) = #{body}\nend\nclass Picture\n  extend Macro\n  gives :label\nend", "class Class\n  def gives(n) = #{body}\nend\nclass Picture\n  gives :label\nend",
       "class Module\n  def gives(n) = #{body}\nend\nclass Picture\n  gives :label\nend", "class Picture\n  class << self\n    def gives(n) = #{body}\n  end\n  gives :label\nend",
       "class Picture\n  def self.gives(n) = #{body}\n  gives :label\nend"]
    end
    ["def give(one, name) = one.define_method(name) { 1 }", "MAKE = Picture.method(:define_method)", "def run(code) = eval(code)", *macros].each do |line|
      status, lines, = rename("--write", ruby: "#{line}\n")
      assert_equal 0, status, [line, lines].inspect
      assert reasons(lines, "assumption").any? { _1.include?("makes a method by a name made at run time") }, [line, lines].inspect
    end
  end

  # A module that the text does not name may be the one that holds the name.
  def test_a_mixin_of_a_module_that_no_text_names_is_an_assumption
    computed = "Object.const_get(\"Ex\#{n}\")"
    lines = ["Picture.include(#{computed})", "class Picture\n  include #{computed}\nend", "class Sheet\n  prepend #{computed}\nend", "one = #{computed}\nPicture.include(one)", "Object.constants.grep(/Ex/).each { |one| Picture.include(Object.const_get(one)) }",
      "Picture.send(:include, #{computed})", "Picture.new.extend(#{computed})", "def give(one, mod) = one.include(mod)", "module Macro\n  def gives(mod) = include(mod)\nend", "Picture.include(*mods)"]
    lines.each do |line|
      status, found, = rename("--write", ruby: "module Extra\n  def label = \"x\"\nend\n#{line}\n")
      assert_equal 0, status, [line, found].inspect
      assert reasons(found, "assumption").any? { _1.match?(/mixes in a module that the text does not name, and ::Extra has a method label|a module the source does not name/) }, [line, found].inspect
      _, found, = rename("--write", ruby: "module Extra\n  def size = \"x\"\nend\n#{line}\n")
      assert reasons(found, "assumption").none? { _1.include?("mixes in a module") }, [line, found].inspect
    end
    _, found, = rename("--write", ruby: "module Extra\n  def label = \"x\"\nend\nclass Note\n  include #{computed}\nend\n")
    assert reasons(found, "assumption").none? { _1.include?("mixes in a module") }, found.inspect
  end

  # A parameter of the type singleton(Object) takes any class.
  def test_a_name_given_to_a_class_typed_as_the_one_of_object_refuses
    ["one.define_method(:label) { 1 }", "one.attr_reader(:label)", "one.send(:attr_accessor, :label)", "one.include(Extra)"].each do |body|
      %w[singleton(Object) singleton(BasicObject) Object Class Module].each do |type|
        assert_refused("label", ruby: "module Extra\n  def label = 1\nend\nclass Give\n  def go(one) = #{body}\nend\n", sig: "class Give\n  def go: (#{type} one) -> untyped\nend\n")
      end
    end
    _, lines, = rename("--write", ruby: "Module.instance_method(:define_method).bind(Picture).call(:label) { 1 }\n")
    assert reasons(lines, "assumption").any? { _1.include?("makes a method by a name made at run time") }, lines.inspect
  end

  def test_a_member_of_a_struct_that_the_rbs_leaves_out_refuses
    assert_refused("Struct.new(:label) may give", ruby: "class Plate < Struct.new(:label)\nend\n", sig: "class Plate < Struct[untyped]\nend\n", classes: %w[::Page ::Plate])
  end

  # What the RBS holds, and what reaches none of the classes.
  def test_names_given_elsewhere_keep_the_rename
    extra = "module Extra\n  def label = \"x\"\nend\n"
    extra_sig = "module Extra\n  def label: () -> String\nend\n"
    ["class Note\n  include Extra\nend\n", "Note.include(Extra)\n", "puts Extra.name\n", "def extra?(one) = one.is_a?(Extra)\n", "Note.define_method(:label) { 1 }\n", "Note.class_eval(\"def label = 1\")\n"].each do |line|
      status, lines, = rename("--write", ruby: extra + line, sig: extra_sig + "class Note\n  include Extra\nend\n")
      assert_equal 0, status, [line, lines].inspect
      assert_includes file("lib/leaf.rb"), "content.label"
    end
  end

  def test_code_that_reads_the_name_in_the_exception_refuses
    assert_refused("may observe the name of title", ruby: "begin\n  Leaf.new.show(nil)\nrescue NameError => e\n  puts e.name\nend\n")
  end

  def test_nil_that_answers_either_name_refuses
    assert_refused("nil answer label", ruby: "class NilClass\n  def label = 1\nend\n")
    assert_refused("the receiver is untyped", ruby: "class NilClass\n  def title = 1\nend\n")
  end
end
