# frozen_string_literal: true

require "test_helper"
require "digest"
require "open3"
require "rbconfig"

# A rename of a method that Active Support's `delegate` calls on another
# object under the same name.
class DelegationsTest < Minitest::Test
  include FixtureProject

  WORD = "no library puts an object of another class in Leaf#content"
  # What Active Support writes for the line, without its own error.
  STAND_IN = <<~RUBY
    class Module
      def delegate(*names, to:, allow_nil: false, private: false)
        names.each { |name| class_eval("def \#{name}(...) = \#{to}\#{"&" if allow_nil}.\#{name}(...)") }
      end
    end
  RUBY
  RUBY_TEXT = <<~RUBY
    class Sheet
      def title = "sheet"
      def size = 1
    end
    class Page < Sheet
    end
    class Section < Sheet
      def title = "section"
    end
    class Note
      def title = "note"
    end
    class Leaf
      LINE

      def initialize(content) = @content = content
      def content = @content
      def shown = title
    end
    class Cover < Leaf
      def title = super.upcase
    end
  RUBY
  SIG = <<~RBS
    class Module
      def delegate: (*Symbol, **untyped) -> untyped
    end
    class Sheet
      def title: () -> String
      def size: () -> Integer
    end
    class Page < Sheet
    end
    class Section < Sheet
      def title: () -> String
    end
    class Note
      def title: () -> String
    end
    class Leaf
      @content: CONTENT
      def initialize: (CONTENT content) -> void
      def content: () -> CONTENT
      def title: () -> String
      def size: () -> Integer
      def shown: () -> String
    end
    class Cover < Leaf
      def title: () -> String
    end
  RBS

  def setup
    @folder = Dir.mktmpdir("tydy-delegations")
  end

  def teardown
    super
    FileUtils.rm_rf(@folder)
  end

  # `row` names the classes that the generator of the templates folder gives
  # for the line, as it does where the association has no type.
  def rename(*options, target: "Sheet#title", to: "label", line: "delegate :title, to: :content", content: "Page | Section", row: nil, ruby: "", sig: "", at: [[14, 11]], declared: true)
    declarations = declared ? SIG : SIG.sub("def title: () -> String\n  def size: () -> Integer\n  def shown") { "def size: () -> Integer\n  def shown" }
    FileUtils.rm_rf(@copy) if @copy
    @copy = nil
    root = copy("apart")
    FileUtils.rm_rf([File.join(root, "lib"), File.join(root, "sig")])
    { "lib/leaf.rb" => RUBY_TEXT.sub("LINE", line) + ruby, "sig/leaf.rbs" => declarations.gsub("CONTENT") { "(#{content})" } + sig }.each do |path, text|
      FileUtils.mkdir_p(File.dirname(File.join(root, path)))
      File.write(File.join(root, path), text)
    end
    read = { "lib/leaf.rb" => Digest::SHA256.file(File.join(root, "lib/leaf.rb")).hexdigest }
    within = row ? [{ classes: row, assumes: WORD, calls: { title: { "lib/leaf.rb" => at } } }] : []
    File.write(File.join(@folder, "templates.json"), JSON.generate({ version: 1, templates: [], apart: { read: read, rows: [], within: within } }))
    File.write(File.join(@folder, "calls.json"), JSON.generate({ version: 1, files: [] }))
    tydy("rename", target, to, "--templates", @folder, *options, fixture: "apart")
  end

  def reasons(lines, kind = "blocker") = kind(lines, kind).map { _1["reason"] }.uniq

  def assert_refused(reason, **)
    status, lines, = rename("--write", **)
    assert_equal 1, status, lines.inspect
    assert reasons(lines).any? { _1.include?(reason) }, lines.inspect
    assert_includes file("lib/leaf.rb"), "class Sheet\n  def title"
  end

  def output(code)
    stand_in = File.join(@folder, "stand_in.rb")
    File.write(stand_in, STAND_IN)
    out, status = Open3.capture2e(RbConfig.ruby, "-r", stand_in, "-r", File.join(@copy, "lib/leaf.rb"), "-e", code)
    assert status.success?, out
    out
  end

  def test_renames_the_delegated_method_with_the_one_behind_it
    status, lines, = rename("--write")

    assert_equal 0, status, lines.inspect
    assert_equal %w[written proven], kind(lines, "result").first.values_at("verdict", "proof")
    text = file("lib/leaf.rb")
    assert_includes text, "delegate :label, to: :content"
    assert_includes text, "def shown = label"
    assert_includes text, "class Cover < Leaf\n  def label = super.upcase"
    assert_includes text, "class Note\n  def title"
    assert_match(/class Leaf\n.*?def label: \(\) -> String/m, file("sig/leaf.rbs"))
    assert_equal "section\nSHEET\n", output("puts Leaf.new(Section.new).shown, Cover.new(Page.new).label")
  end

  def test_a_key_with_no_value_keeps_its_name
    ruby = "class Leaf\n  def card = { title:, one: 1 }\n  def shared = card.merge(title:)\nend\n"
    status, lines, = rename("--write", ruby: ruby, sig: "class Leaf\n  def card: () -> Hash[Symbol, untyped]\n  def shared: () -> Hash[Symbol, untyped]\nend\n")
    assert_equal 0, status, lines.inspect
    assert_includes file("lib/leaf.rb"), "def card = { title: label, one: 1 }\n  def shared = card.merge(title: label)"
    assert_equal "section\n", output("puts Leaf.new(Section.new).shared.fetch(:title)")
  end

  # A list with no name of the two says nothing, and one that the text does
  # not show is said.
  def test_a_list_of_other_names
    ["delegate *%i[size], to: :content", "extend Forwardable\n  def_delegator :@content, :size, :title_size", "NAMES = %i[size].freeze\n  NAMES.each { |name| delegate name, to: :content }"].each do |line|
      _, lines, = rename(line: line, sig: "class Leaf\n  NAMES: Array[Symbol]\nend\n")
      refute (reasons(lines) + reasons(lines, "assumption")).any? { _1.match?(/made at run time|makes title/) }, [line, lines].inspect
    end
    _, lines, = rename(line: "def self.hand(*names) = delegate(*names, to: :content)", sig: "class Leaf\n  def self.hand: (*Symbol) -> untyped\nend\n")
    assert reasons(lines, "assumption").any? { _1.include?("makes a method that calls a name made at run time") }, lines.inspect
    # Another reference may put the name into the list, and another name may
    # stand for the method that reads it.
    ["NAMES = []\n  list = NAMES\n  list << :title\n  delegate(*NAMES, to: :content)", "NAMES = []\n  NAMES.tap { |list| list << :title }\n  delegate(*NAMES, to: :content)", "names = []\n  fill(names)\n  delegate(*names, to: :content)",
     "class << self\n    alias_method :passes, :delegate\n  end\n  passes :title, to: :content", "class << self\n    alias passes delegate\n  end\n  passes :title, to: :content", "method(:delegate).unbind.bind(self).call(:title, to: :content)",
     "NAMES = []\n  list = NAMES << :size\n  list << :title\n  delegate(*NAMES, to: :content)", "NAMES = []\n  fill(NAMES << :size)\n  delegate(*NAMES, to: :content)", "NAMES = []\n  def self.keep = NAMES << :size\n  keep << :title\n  delegate(*NAMES, to: :content)",
     "NAMES = []\n  [1].map { NAMES << :size }.first << :title\n  delegate(*NAMES, to: :content)", "NAMES = []\n  (NAMES.empty? ? NAMES : []) << :title\n  delegate(*NAMES, to: :content)", "NAMES = []\n  list = (NAMES << :size if NAMES)\n  list << :title\n  delegate(*NAMES, to: :content)",
     "NAMES = %i[size]\n  NAMES.fill(:title)\n  delegate(*NAMES, to: :content)", "NAMES = %i[size]\n  NAMES[0], _ = :title, 1\n  delegate(*NAMES, to: :content)", "NAMES = %i[size]\n  NAMES[0] ||= :title\n  delegate(*NAMES, to: :content)",
     "NAMES = {}\n  NAMES.merge!({ size: 1 }, { size: 1 }) { :title }\n  delegate(*NAMES.values, to: :content)", "names = [:size]\n  names, _ = %i[a], 1\n  names += tail\n  delegate(*names, to: :content)",
     "name = \"ti\"\n  name << \"tle\"\n  delegate(name, to: :content)", "name = \"ti\"\n  name += \"tle\"\n  delegate(name, to: :content)", "NAME = \"ti\"\n  NAME << \"tle\"\n  delegate(NAME, to: :content)", "name = :a\n  name = \"\#{name}title\"\n  delegate(name, to: :content)",
     "%i[title].each { |name| [[name, { to: :content }]].each { |one, more| delegate(one, more) } }", "NAMES = %i[size] + %i[title]\n  delegate(*NAMES, to: :content)"].each do |line|
      _, lines, = rename(line: line, sig: "class Leaf\n  NAMES: Array[Symbol]\n  def self.fill: (untyped) -> untyped\n  def self.keep: () -> untyped\n  def self.tail: () -> untyped\n  def self.passes: (*untyped, **untyped) -> untyped\nend\n")
      assert (reasons(lines) + reasons(lines, "assumption")).any? { _1.match?(/calls a name made at run time|makes title/) }, [line, lines].inspect
    end
  end

  # A method of the project's own takes no target.
  def test_a_delegate_of_the_project
    ruby = "class Picker\n  def self.delegate(items) = items\nend\nclass Box\n  ITEMS = %i[title].freeze\n  def open(items) = Picker.delegate(items)\n  def all = Picker.delegate(ITEMS)\nend\n"
    _, lines, = rename(ruby: ruby, sig: "class Picker\n  def self.delegate: (untyped) -> untyped\nend\nclass Box\n  ITEMS: Array[Symbol]\n  def open: (untyped) -> untyped\n  def all: () -> untyped\nend\n")
    refute (reasons(lines) + reasons(lines, "assumption")).any? { _1.match?(/made at run time|makes title/) }, lines.inspect
  end

  # Each makes the method from a list, which the rename does not follow.
  def test_refuses_a_name_that_a_list_hands_to_delegate
    ["delegate *%i[title size], to: :content", "%i[title size].each { |name| delegate name, to: :content }", "%i[title size].each { |name| delegate(name, to: :content) }",
     "NAMES = %i[title size]\n  delegate(*NAMES, to: :content)", "NAMES = %i[title size].freeze\n  NAMES.each { delegate it, to: :content }", "names = [:title, :size]\n  delegate(*names, to: :content)", "extend Forwardable\n  def_delegators :@content, *%i[title size]", "extend Forwardable\n  def_delegator :@content, :title",
     "extend Forwardable\n  def_delegators :@content, :title, :size", "extend Forwardable\n  instance_delegate %i[title size] => :@content",
     "extend Forwardable\n  delegate [:title] => :@content", "extend Forwardable\n  delegate title: :@content", "extend Forwardable\n  delegate \"title\" => :@content", "extend Forwardable\n  delegate({ title: :@content })",
     "extend Forwardable\n  delegate(%i[title size] => :@content)", "extend Forwardable\n  delegate %i[size] => :@content, :title => :@content", "extend Forwardable\n  MAP = { title: :@content }.freeze\n  delegate(**MAP)",
     "extend Forwardable\n  MAP = { title: :@content }\n  delegate MAP", "extend Forwardable\n  map = { title: :@content }\n  delegate map", "extend Forwardable\n  map = {}\n  map[:title] = :@content\n  delegate map", "extend Forwardable\n  instance_delegate title: :@content",
     "NAMES = []\n  NAMES << :title\n  delegate(*NAMES, to: :content)", "names = []\n  names.push(:size, :title)\n  delegate(*names, to: :content)", "NAMES = %i[size]\n  NAMES.concat(%i[title])\n  NAMES.each { |name| delegate name, to: :content }",
     "NAMES = []\n  NAMES << :size << :title\n  delegate(*NAMES, to: :content)", "NAMES = []\n  NAMES.push(:size).push(:title)\n  delegate(*NAMES, to: :content)", "NAMES = []\n  (NAMES << :size).concat([:title])\n  delegate(*NAMES, to: :content)",
     "names = []\n  names << :size << :a << :title\n  delegate(*names, to: :content)", "names = []\n  names += [:title]\n  delegate(*names, to: :content)", "names = nil\n  names ||= [:title]\n  delegate(*names, to: :content)", "names = [:size]\n  names &&= [:title]\n  delegate(*names, to: :content)",
     "names = [:size]\n  names |= %i[title]\n  delegate(*names, to: :content)", "names = [:size]\n  names.freeze\n  names += %i[a]\n  names += %i[title]\n  names.each { delegate it, to: :content }", "NAMES = []\n  NAMES.each(&:to_s).push(:title)\n  delegate(*NAMES, to: :content)",
     "names = %i[size]\n  names.insert(0, :title)\n  delegate(*names, to: :content)", "NAMES ||= %i[title]\n  delegate(*NAMES, to: :content)", "NAMES, OTHER = %i[title], 1\n  delegate(*NAMES, to: :content)"].each do |line|
      status, lines, = rename(line: line, sig: "class Leaf\n  NAMES: Array[Symbol]\nend\n")
      assert_equal 1, status, line
      assert reasons(lines).any? { _1.include?("makes title, which calls the method of that name") }, [line, reasons(lines)].inspect
    end
  end

  def test_a_class_whose_interface_declares_the_method
    shared = "%a{implemented_by: ::Leaf}\ninterface _Leaf\n  def title: () -> String\nend\nclass Leaf\n  include _Leaf\nend\n"
    status, lines, = rename("--write", target: "Sheet#title", sig: shared, declared: false)
    assert_equal 0, status, lines.inspect
    assert_includes file("lib/leaf.rb"), "def shown = label"
    assert_includes file("sig/leaf.rbs"), "interface _Leaf\n  def label: () -> String"

    other = "module Named\n  def title: () -> String\nend\nclass Leaf\n  include Named\nend\n"
    assert_refused("literal", sig: other, ruby: "module Named\n  def title = \"named\"\nend\nclass Leaf\n  include Named\nend\n", declared: false)
  end

  def test_the_library_of_the_name_is_no_other_body
    status, lines, = rename("--write", ruby: "require \"delegate\"\n")
    assert_equal 0, status, lines.inspect
    assert_refused("literal", ruby: "require \"delegate\"\ndef require(name) = define_method(name) {}\n")
    assert_refused("literal", ruby: "library \"delegate\"\n")
  end

  def test_keeps_the_other_names_and_the_options_of_the_line
    line = "delegate :size, :title, to: :content, allow_nil: true, private: true"
    status, lines, = rename("--write", line:)
    assert_equal 0, status, lines.inspect
    assert_includes file("lib/leaf.rb"), line.sub(":title", ":label")
  end

  def test_a_row_of_the_generator_names_the_classes_and_is_an_assumption
    status, lines, = rename("--write", content: "untyped", row: %w[::Page ::Section])
    assert_equal 0, status, lines.inspect
    assert_includes reasons(lines, "assumption"), "#{WORD}, so the line delegates to the family's title"
    assert_includes file("lib/leaf.rb"), "delegate :label, to: :content"

    status, lines, = rename("--strict", content: "untyped", row: %w[::Page ::Section])
    assert_equal 1, status
    assert_includes reasons(lines), "#{WORD}, so the line delegates to the family's title"
  end

  def test_a_line_that_may_reach_another_method_refuses
    assert_refused("reaches ::Section#title, ::Sheet#title and also ::Note#title", content: "Page | Section | Note")
    assert_refused("reaches ::Section#title, ::Sheet#title and also ::Note#title", content: "untyped", row: %w[::Page ::Section ::Note])
    literal = "names the method by a literal"
    assert_refused(literal, content: "untyped")
    assert_refused(literal, content: "untyped", row: %w[::Page], at: [[14, 12]])
    assert_refused(literal, content: "untyped", row: %w[::Page ::Unknown])
  end

  def test_a_class_below_that_gives_another_object_refuses
    assert_refused("names the method by a literal", content: "Page",
      ruby: "class Draft < Leaf\n  def content = Note.new\nend\n", sig: "class Draft < Leaf\n  def content: () -> Note\nend\n")
  end

  def test_a_line_in_another_form_refuses
    ["delegate :title, to: :content, prefix: :leaf", "delegate :title, to: :content, prefix: true", "delegate :title, to: \"content\"",
     "delegate \"title\", to: :content", "delegate :title, to: :@content", "delegate :title, to: :class", "delegate :title, **{ to: :content }",
     "delegate :title, :title, to: :content", "NAMES = delegate(:title, to: :content)", "[1].each { delegate :title, to: :content }",
     "delegate :title, to: :content if true", "def self.go = delegate(:title, to: :content)"].each do |line|
      status, lines, = rename("--write", line:)
      assert_equal 1, status, line + lines.inspect
    end
  end

  def test_another_delegate_or_another_body_refuses
    assert_refused("literal", ruby: "class Module\n  def delegate(*names, to:) = names\nend\n")
    assert_refused("literal", ruby: "module Tools\n  def delegate(*names, to:) = names\nend\nLeaf.extend(Tools)\n")
  end

  def test_a_line_that_makes_the_new_name_too_refuses
    assert_refused("::Leaf#label already exists", line: "delegate :title, :label, to: :content", sig: "class Leaf\n  def label: () -> String\nend\n")
    shared = "%a{implemented_by: ::Leaf}\ninterface _Leaf\n  def title: () -> String\nend\nclass Leaf\n  include _Leaf\nend\n"
    assert_refused("may give a class or an object the method label", line: "delegate :title, :label, to: :content", sig: shared, declared: false)
  end

  # A picture without the method, as Active Record makes it, answers what it
  # holds an attribute of. The line itself writes no attribute's name.
  def test_a_record_behind_the_line_that_lacks_the_method
    record = { content: "untyped", row: %w[::Page ::Picture], ruby: "class Picture\nend\n",
               sig: "module ActiveModel\n  module AttributeMethods\n    def method_missing: (untyped method, *untyped) -> untyped\n  end\nend\nclass Picture\n  include ActiveModel::AttributeMethods\nend\n" }
    status, lines, = rename("--write", **record)
    assert_equal 0, status, lines.inspect
    assert reasons(lines, "assumption").any? { _1.include?("::Picture may stand at the call and has no method title") }, lines.inspect
    assert_refused("may answer it in its method_missing", **record, ruby: "class Picture\nend\nCOLUMNS = %i[title]\n")
    assert_refused("may answer it in its method_missing", **record, ruby: "class Picture\nend\nCOLUMNS = [\"label\"]\n")
  end

  def test_a_title_of_a_test_is_no_attribute
    record = { content: "untyped", row: %w[::Page ::Picture],
               sig: "module ActiveModel\n  module AttributeMethods\n    def method_missing: (untyped method, *untyped) -> untyped\n  end\nend\nclass Picture\n  include ActiveModel::AttributeMethods\nend\n" }
    title = "class Picture\nend\nclass LeafTest\n  test \"title is the label\" do\n  end\nend\n"
    sig = record[:sig] + "class LeafTest\n  def self.test: (String) { () -> void } -> void\nend\n"
    status, lines, = rename("--write", **record, ruby: title, sig:)
    assert_equal 0, status, lines.inspect
    status, lines, = rename("--write", **record, ruby: "group(:test) {}\n#{title}", sig: "#{sig}class Object\n  def group: (Symbol) { () -> void } -> void\nend\n")
    assert_equal 0, status, lines.inspect
    own = "class LeafTest\n  def self.test(columns) = columns\nend\n"
    assert_refused("may answer it in its method_missing", **record, ruby: title + own, sig:)
    assert_refused("may answer it in its method_missing", **record, ruby: title + "LeafTest.define_singleton_method(:test) { |columns| columns }\n", sig:)
  end

  def test_a_macro_of_the_name_from_a_library_refuses
    assert_refused("literal", sig: "module Gem::Macros\n  def delegate: (*Symbol, **untyped) -> untyped\nend\nclass Leaf\n  extend Gem::Macros\nend\n")
  end

  def test_a_name_that_the_delegating_class_has_refuses
    assert_refused("::Leaf#label already exists", ruby: "class Leaf\n  def label = 1\nend\n", sig: "class Leaf\n  def label: () -> Integer\nend\n")
    assert_refused("::Cover#label already exists", ruby: "class Cover\n  def label = 1\nend\n", sig: "class Cover\n  def label: () -> Integer\nend\n")
  end

  def test_nil_behind_the_line_raises_on_both_names_or_refuses
    status, lines, = rename("--write", content: "Page?")
    assert_equal 0, status, lines.inspect
    assert_refused("content may be nil, and nil may answer inspect", content: "Page?", to: "inspect")
  end

  def test_an_untyped_call_of_the_delegated_method_refuses
    assert_refused("the receiver is untyped", ruby: "def show(leaf) = leaf.title\n", sig: "class Object\n  def show: (untyped leaf) -> untyped\nend\n")
  end

  def test_the_delegating_class_alone_refuses
    status, lines, = rename("--write", target: "Leaf#title")
    assert_equal 1, status, lines.inspect
  end

  def test_a_change_of_another_kind_does_not_follow_the_line
    rename
    status, lines, = tydy("delete", "Sheet#title", fixture: "apart")
    assert_equal 1, status, lines.inspect
  end
end
