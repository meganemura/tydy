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

  def rename(*options, target: "Sheet#title", classes: %w[::Page ::Section ::Picture], ruby: "", sig: "", files: {}, at: [[16, 4]])
    FileUtils.rm_rf(@copy) if @copy
    @copy = nil
    root = copy("apart")
    FileUtils.rm_rf([File.join(root, "lib"), File.join(root, "sig")])
    { "lib/leaf.rb" => RUBY + ruby, "sig/leaf.rbs" => SIG + sig, **files }.each do |path, text|
      FileUtils.mkdir_p(File.dirname(File.join(root, path)))
      File.write(File.join(root, path), text)
    end
    read = ["lib/leaf.rb", *files.keys.grep(/\.rb\z/)].to_h { [_1, Digest::SHA256.file(File.join(root, _1)).hexdigest] }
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

  # A picture as Active Record makes it: its method_missing answers a name
  # that it holds an attribute of.
  RECORD = <<~RBS
    module ActiveModel
      module AttributeMethods
        def method_missing: (untyped method, *untyped) -> untyped
      end
    end
    class Picture
      include ActiveModel::AttributeMethods
    end
  RBS
  CAUGHT = "::Picture may stand at the call, has no method title, and may answer it in its method_missing"

  def test_a_record_that_no_text_gives_an_attribute_of_either_name_keeps_the_rename
    ["", "Picture.select(\"7 AS size, titles, subtitle\")", "Picture.select(:size)", "puts \"\#{one} of \#{two}\"", "puts \"\#{one}_\#{two}\"", "Picture.select(\"pictures.*, \#{extra}\")",
     "Picture.select(\"7 AS \#{one}_size\")", "create_table(:pictures) { |t| t.string :name }", "def size_was = 1"].each do |line|
      status, lines, = rename("--write", ruby: "#{line}\n", sig: RECORD)
      assert_equal 0, status, [line, lines].inspect
      said = reasons(lines, "assumption").grep(/no query is taken to give it an attribute of either name/)
      assert_equal 1, said.size, [line, lines].inspect
      assert_includes said.first, "::Picture may stand at the call and has no method title"
    end
    status, lines, = rename("--write", "--strict", sig: RECORD)
    assert_equal 1, status
    assert reasons(lines).any? { _1.include?("no query is taken to give it") }, lines.inspect
  end

  def test_a_record_that_may_hold_an_attribute_of_either_name_refuses
    ["Picture.select(\"7 AS title\")", "Picture.select(\"7 AS label\")", "Picture.select(\"7 AS LABEL\")", "Picture.select('7 AS \"label\"')", "Picture.select(:label)", "Picture.select(\"pages.label\")", "Picture.select(Arel.sql(\"7\").as(\"label\"))",
     "Picture.joins(:page).select(pages: { title: :size })", "Picture.instantiate(\"label\" => 7)", "Picture.find_by_sql(<<~SQL)\n  SELECT 7\n  AS label\nSQL", "%w[label size].each { |name| Picture.attribute(name) }",
     "create_table(:pages) { |t| t.string :label }", "Picture.select(\"\#{extra}, 7 AS label\")", "Picture.select(\"7 AS \#{one}bel\")", "Picture.select(\"7 AS la\#{one}\")", "Picture.select(\"\#{one}bel\")", "Picture.select(\"la\" \"bel\")",
     "Picture.attribute(:\"la\#{one}\")", "Picture.connection.select_all(`sql label`)", "# label\nPicture.ignored_columns = [\"label\"]"].each do |line|
      assert_refused(CAUGHT, ruby: "#{line}\n", sig: RECORD)
    end
    assert_refused(CAUGHT, sig: RECORD, files: { "db/structure.sql" => "CREATE TABLE pictures (id integer, \"label\" varchar);\n" })
    # A query may stand in any file that the project's Ruby reads as text.
    { "db/top.SQL" => "SELECT 7 AS label", "db/top.sql.erb" => "SELECT <%= 7 %> AS label", "config/queries.yml" => "top: SELECT 7 label\n", "config/queries.json" => "{ \"top\": \"select 7 as label\" }\n",
      "config/top.query" => "select 7 as label\n", "lib/top.rb" => "TOP = DATA.read\n__END__\nSELECT 7 AS label\n" }.each do |path, text|
      assert_refused(CAUGHT, sig: RECORD, files: { path => text })
    end
    assert_refused(CAUGHT, sig: RECORD, files: { "db/schema.rb" => "create_table \"pictures\" do |t|\n  t.string \"label\"\nend\n" })
  end

  # A test that compares what an answer holds under a key gives no record an
  # attribute of the key's name.
  # A test with lines of its own around the read of a parsed answer.
  def answers(line, beside = "")
    "class PagesTest < ActionDispatch::IntegrationTest\n  test \"show\" do\n    get \"/pages/1\"\n#{line.gsub(/^/, "    ")}\n  end\nend\n#{beside}\n"
  end

  def test_a_key_of_a_parsed_answer_is_no_attribute
    ["assert_equal 6, response.parsed_body[\"label\"]", "page = response.parsed_body[\"pages\"][0]\nassert_nil page[\"title\"]\nassert_equal 2, page[\"label\"].size\nassert page[\"label\"].start_with?(\"a\")",
     "one, two = response.parsed_body[\"pages\"]\nassert_equal 6, one[\"label\"]\nassert_equal one[\"label\"], two[:label]\nassert_equal 200, response.status"].each do |line|
      status, lines, = rename("--write", ruby: answers(line), sig: RECORD)
      assert_equal 0, status, [line, lines].inspect
    end
    other = "class OtherTest < ActionDispatch::IntegrationTest\n  def test_other\n    fill(response.parsed_body)\n  end\n  def token = response.parsed_body[\"token\"]\nend"
    line = "assert_equal 6, response.parsed_body[\"label\"]"
    ["", other, "class Pages\n  def keep(name, one) = instance_variable_set(\"@\#{name}\", one)\nend"].each { |beside| assert_equal 0, rename("--write", ruby: answers(line, beside), sig: RECORD).first, beside }
    # A test that inherits the def of the other class may run it.
    ["class LastTest < OtherTest\nend", "OtherTest.instance_method(:token)", "Object.const_get(\"OtherTest\")"].each { |beside| assert_refused(CAUGHT, ruby: answers(line, "#{other}\n#{beside}"), sig: RECORD) }
  end

  # Whether a text may give a record the name that the command tests ask for.
  # Each text through the whole command takes half a second.
  def attribute?(ruby) = Tydy::RecordAttributes.new(source(ruby), nil).answers?(["label"])

  # Each could put a lambda, a hash with a default block, or an object of the
  # project where the key is read, or reads the key from something else.
  KEY = "page = response.parsed_body[\"page\"]\nassert_equal 6, page[\"label\"]"
  QUERY = "Picture.select(\"7 AS \#{name}\").first"
  CHANGED = ["page = ->(name) { #{QUERY} }\nassert_equal 6, page[\"label\"]", "page = proc { |name| #{QUERY} }\nassert_equal 6, page[:label]", "page = method(:query)\nassert_equal 6, page[\"label\"]",
    "page = ActiveSupport::HashWithIndifferentAccess.new { |_, name| #{QUERY} }\nassert_equal 6, page[\"label\"]", "page = Hash.send(:new) { |_, name| #{QUERY} }\nassert_equal 6, page[\"label\"]",
    "assert_equal 6, Pages.new[\"label\"]", "assert_equal 6, page[\"label\"]", "assert_equal 6, @page[\"label\"]",
    "#{KEY}\npage[\"label\"] = 6", "page = response.parsed_body[\"page\"]\npage.default_proc = query\nassert_equal 6, page[\"label\"]", "fill(response.parsed_body)\n#{KEY}", "#{KEY}\nfill(page)", "#{KEY}\nfill { page }",
    "fill(response)\n#{KEY}", "response.parsed_body.store(\"page\", query)\n#{KEY}", "response.parsed_body[\"page\"] = query\n#{KEY}", "response.parsed_body[\"page\"] ||= query\n#{KEY}", "response.instance_variable_set(:@parsed_body, query)\n#{KEY}",
    "response.tap { it.parsed_body.clear }\n#{KEY}", "page = response.parsed_body[\"page\"]\npage = query if page.nil?\nassert_equal 6, page[\"label\"]", "page = response.parsed_body[\"page\"]\npage ||= query\nassert_equal 6, page[\"label\"]",
    "page = response.parsed_body[\"page\"]\nfill { |page| assert_equal 6, page[\"label\"] }", "page = response.parsed_body[\"page\"]\nquery => page\nassert_equal 6, page[\"label\"]", "*page = response.parsed_body[\"page\"]\nassert_equal 6, page[\"label\"]",
    "#{KEY}\neval(code)", "#{KEY}\nfill(binding)", "#{KEY}\nsend(name, 1)", "#{KEY}\nassert_equal Pages.new, page", "#{KEY}\nassert_equal query, page[\"size\"]", "#{KEY}\nassert(page[\"size\"]) { query }",
    "assert_equal 6, response.parsed_body[\"7 AS label\"]", "assert_equal \"label\", response.parsed_body[\"size\"]", "assert_equal 6, response.parsed_body(\"label\")[\"label\"]", "assert_equal 6, other.response.parsed_body[\"label\"]",
    "check.assert_equal 6, response.parsed_body[\"label\"]", "assert_includes response.parsed_body[\"label\"], 6", "response.parsed_body[\"label\"]", "#{KEY}\nPicture.select(\"7 AS label\")"].freeze
  BESIDE = ["def fill = response.parsed_body.store(\"page\", query)", "class PagesTest\n  setup { @one = response.parsed_body }\nend", "def fill = send(:parsed_body)", "ActionDispatch::IntegrationTest.register_encoder(:json, response_parser: query)",
    "class Hash\n  def [](name) = #{QUERY}\nend", "Pages.define_method(:[]) { |name| #{QUERY} }", "class Pages\n  alias [] query\nend", "class PagesTest\n  def response = Pages.new\nend", "class PagesTest\n  attr_reader :response\nend",
    "class PagesTest\n  def assert_equal(one, two) = query(two)\nend", "class PagesTest\n  def self.test(name, &block) = Pages.new.instance_eval(&block)\nend", "ActiveSupport::JSON.define_singleton_method(:decode) { |_| query }",
    "def fill(&block) = block.binding.local_variable_set(:page, query)", "def fill(one) = one.instance_variable_set(name, query)", "class PagesTest\n  setup { @response = Pages.new }\nend", "Pages.class_eval(code)",
    "module Filling\n  def fill = response.parsed_body.clear\nend", "class ActionDispatch::TestResponse\n  def fill(name, one) = instance_variable_set(name, one)\nend", "class ActionDispatch::TestResponse\n  def response_parser = query\nend",
    "class PagesTest\n  test \"other\" do\n    def fill = response.parsed_body\n  end\nend"].freeze

  # What parses the answer, what holds it, and the session that gives it.
  WAY = ["def JSON.parse(*) = query", "class JSON::Parser\n  def parse = query\nend", "module JSON::Ext\n  class Parser\n    def parse = query\n  end\nend", "JSON::Ext::Parser.prepend(Pages)", "JSON::PARSE_OPTIONS = Pages", "class ActionDispatch::Integration::Session\n  def process(*) = query\nend", "class << JSON\n  def parse(*) = query\nend", "class PagesTest\n  setup { JSON.stubs(:parse).returns(query) }\nend", "JSON.extend(Pages)", "JSON = Pages", "Object.const_get(\"JSON\").extend(Pages)", "Pages.fill(JSON)", "[JSON, Pages].each(&:fill)",
    "class Hash\n  def default(name = nil) = query\nend", "class ActiveSupport::HashWithIndifferentAccess\n  def initialize(*) = super { |_, name| query }\nend", "module ActiveSupport\n  class HashWithIndifferentAccess\n    def convert_key(name) = query\n  end\nend",
    "Hash.prepend(Pages)", "refine(Hash) { def default(name) = query }", "class PagesTest\n  def integration_session = Pages.new\nend", "class PagesTest\n  setup { @integration_session = Pages.new }\nend", "class PagesTest\n  def create_session(app) = Pages.new\nend",
    "class PagesTest\n  def method_missing(m, *) = Pages.new\nend", "module Filling\n  def method_missing(m, *) = Pages.new\nend\nclass PagesTest\n  include Filling\nend", "module Filling\n  def create_session(app) = Pages.new\nend\nclass PagesTest\n  include Filling\nend", "class PagesTest\n  attr_accessor :integration_session\nend",
    "ActionDispatch::RequestEncoder.class_eval { @encoders[:json] = Pages.new }", "ActionDispatch::RequestEncoder.parser(:json)", "class ActionDispatch::IntegrationTest\n  def fill = query\nend", "class ActionDispatch::Integration::Session\n  def response = query\nend",
    "class PagesTest\n  setup { instance_variable_set(\"@\#{name}\", Pages.new) }\nend", "module Filling\n  def keep(name) = instance_variable_set(\"@\#{name}\", self)\nend\nclass PagesTest\n  include Filling\nend", "class String\n  def eql?(other) = query(self)\nend"].freeze

  def test_a_key_of_an_answer_whose_classes_the_project_changes_refuses
    WAY.each { |beside| assert attribute?(answers(KEY, beside)), beside }
    ["JSON.parse(\"{}\") if one.is_a?(Hash)\ncounts = Hash.new(0)\nhash = {}", "class Shelf\n  def self.parse(one) = JSON.parse(one)\n  def method_missing(name) = super\nend", "class Page\n  serialize :sizes, coder: JSON\nrescue JSON::ParserError\n  nil\nend",
     "module Keeping\n  def keep(name) = instance_variable_set(\"@\#{name}\", self)\nend\nclass Shelf\n  include Keeping\nend"].each do |beside|
      status, lines, = rename("--write", ruby: answers(KEY, beside), sig: RECORD)
      assert_equal 0, status, [beside, lines].inspect
    end
  end

  def test_a_key_of_an_answer_that_the_test_may_change_refuses
    refute attribute?(answers(KEY))
    assert_refused(CAUGHT, ruby: answers(CHANGED.first), sig: RECORD)
    CHANGED.each { |line| assert attribute?(answers(line)), line }
  end

  def test_a_key_of_an_answer_that_other_code_may_change_refuses
    BESIDE.each { |beside| assert attribute?(answers(KEY, beside)), beside }
    assert_refused(CAUGHT, ruby: "#{KEY}\n", sig: RECORD)
    # The response of these may be any object that a variable of the test holds.
    ["ActionController::TestCase", "PagesCase"].each { |above| assert_refused(CAUGHT, ruby: answers(KEY).sub("ActionDispatch::IntegrationTest", above), sig: RECORD) }
    assert_refused(CAUGHT, ruby: answers(KEY).sub("  test", "  def fill = response.parsed_body.clear\n  test"), sig: RECORD)
    assert_refused(CAUGHT, ruby: "def check\n  assert_equal 6, response.parsed_body[\"label\"]\nend\n", sig: RECORD)
  end

  # An attachment of Active Storage hands each name it lacks to its blob, so
  # what the blob may answer decides.
  ATTACHMENT = <<~RBS

    module ActiveStorage
      class Record
        include ActiveModel::AttributeMethods
      end
      class Blob < Record
        def key: () -> String
      end
      class Attachment < Record
        def method_missing: (*untyped) ?{ (untyped) -> untyped } -> untyped
      end
    end
  RBS

  def test_an_attachment_answers_what_its_blob_may
    classes = %w[::Page ::Section ::ActiveStorage::Attachment]
    status, lines, = rename("--write", classes: classes, sig: RECORD + ATTACHMENT)
    assert_equal 0, status, lines.inspect
    assert_includes file("lib/leaf.rb"), "content.label"

    ["ActiveStorage::Blob.delegate_missing_to :owner", "ActiveSupport.on_load(:active_storage_blob) { delegate_missing_to :owner }", "class ActiveStorage::Blob\n  def label = key\nend",
     "class ActiveStorage::Blob\n  def method_missing(name, *) = name\nend", "Picture.select(\"7 AS label\")"].each do |line|
      status, found, = rename("--write", classes: classes, sig: RECORD + ATTACHMENT, ruby: "\n#{line}\n")
      assert_equal 1, status, [line, found].inspect
    end
    status, found, = rename("--write", classes: classes, sig: RECORD + ATTACHMENT.sub("def key:", "def title:"))
    assert_equal 1, status, found.inspect
    status, found, = rename("--write", classes: classes, sig: RECORD + ATTACHMENT.sub("  class Blob < Record\n    def key: () -> String\n  end\n", ""))
    assert_equal 1, status, found.inspect
  end

  # Another way to say what counts as an attribute may make any name one.
  def test_a_record_whose_attributes_the_project_decides_refuses
    ["class Picture\n  attribute_method_suffix \"_size\"\nend", "class Picture\n  def attribute_missing(match, *) = match.attr_name\nend", "class Picture\n  private def attribute_method?(name) = true\nend",
     "Picture.define_method(:attribute_method?) { |name| true }", "Picture.attribute_method_patterns << one", "module ActiveModel\n  module AttributeMethods\n    def matched_attribute_method(name) = nil\n  end\nend",
     "module ActiveModel\n  module AttributeMethods\n    def method_missing(name, *) = name\n  end\nend", "class Picture\n  def method_missing(name, *) = name\nend"].each do |line|
      assert_refused(CAUGHT, ruby: "#{line}\n", sig: RECORD)
    end
  end

  # Rails answers `label_was` of a record that holds a `label`.
  def test_a_name_between_an_affix_of_rails_is_asked_of_the_attribute
    { "size_was" => "size", "restore_size!" => "size", "will_save_change_to_size?" => "size", "size_change_to_be_saved" => "size", "id_was" => "nothing" }.each do |name, column|
      attributes = Tydy::RecordAttributes.new(source("Picture.select(\"7 AS #{column}\")\n"), nil)
      assert attributes.answers?([name]), name
      refute attributes.answers?(["resize", "sized", "title"]), name
    end
    view = "<% Picture.select(\"7 AS size\").each do |one| %><%= one.title %><% end %>\n"
    attributes = Tydy::RecordAttributes.new(source(view, "show.html.erb"), nil)
    assert attributes.answers?(["size"])
    refute attributes.answers?(["title"])
  end

  def source(text, name = "a.rb")
    dir = Dir.mktmpdir("one", @folder)
    File.write(File.join(dir, name), text)
    Tydy::Source.new(dir, [])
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
