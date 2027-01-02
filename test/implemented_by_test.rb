# frozen_string_literal: true

require_relative "test_helper"

# A call through an interface that lists the classes behind it with
# `%a{implemented_by: ...}` reaches those classes, as a call on a union of
# them would. Without the list, or with a list tydy can show is wrong, the
# call is refused.
class ImplementedByTest < Minitest::Test
  include FixtureProject

  FIXTURE = "implemented_by"
  SIG = "sig/shelf.rbs"
  RUBY = "lib/shelf.rb"
  LIST = "%a{implemented_by: ::Page, ::Section}"

  def test_a_call_through_a_listed_interface_is_renamed_with_the_family
    status, lines, = tydy("rename", "Article#title", "label", "--write", fixture: FIXTURE)
    assert_equal 0, status, lines.inspect
    assert_includes file(RUBY), %("# " + label)
    assert_includes file(SIG), "interface _Titled\n  def label: () -> String\nend"
    assert_equal ["class Note\n  def title"], file(SIG).scan(/class \w+\n  def title/), file(SIG)
  end

  def test_a_class_outside_the_list_leaves_the_call
    status, lines, = tydy("rename", "Note#title", "label", "--write", fixture: FIXTURE)
    assert_equal 0, status, lines.inspect
    assert_includes file(RUBY), %("# " + title)
    assert_includes file(SIG), "interface _Titled\n  def title: () -> String\nend"
  end

  def test_an_interface_with_no_list_keeps_the_refusal
    edit(SIG) { _1.sub("%a{implemented_by: ::Page, ::Section}\n", "") }
    assert_refused("Article#title", "the call goes through the interface ::_Titled#title, and an object of ::Article may stand behind it")
  end

  def test_a_list_that_reaches_another_method_of_the_name_is_refused
    edit(SIG) { _1.sub("::Page, ::Section}", "::Page, ::Section, ::Note}") }
    assert_refused("Article#title",
      "the interface ::_Titled lists ::Page, ::Section, ::Note, and a call through it reaches ::Article#title, ::Section#title and also ::Note#title")
  end

  def test_a_partial_rename_points_to_the_whole_family_without_changing_it
    edit(SIG) { _1.sub("::Page, ::Section}", "::Page, ::Section, ::Note}") }
    before = [file(RUBY), file(SIG)]
    status, lines, = tydy("rename", "Article#title", "label", "--write", fixture: FIXTURE)
    assert_equal 1, status, lines.inspect
    advice = kind(lines, "blocker").map { _1["fix"] }.join
    assert_includes advice, "tydy refs ::_Titled#title"
    status, lines, = tydy("refs", "::_Titled#title", fixture: FIXTURE)
    assert_equal 0, status, lines.inspect
    assert_equal %w[::Article#title ::Note#title ::Section#title], lines.last.dig("result", "family").sort
    assert_equal before, [file(RUBY), file(SIG)]
  end

  def test_an_includer_the_list_leaves_out_is_refused
    edit(SIG) { _1.sub("class Note\n", "class Note\n  include Headed\n") }
    edit(RUBY) { _1.sub("class Note\n", "class Note\n  include Headed\n") }
    assert_refused("Article#title", "::Note includes ::Headed, whose self type is ::_Titled, and the implemented_by annotation does not list it")
  end

  def test_a_class_no_rbs_declares_is_refused
    edit(SIG) { _1.sub("::Page, ::Section}", "::Page, ::Section, ::Shelf}") }
    assert_refused("Article#title", "the implemented_by annotation of ::_Titled lists ::Shelf, which no RBS declares as a class")
  end

  def test_a_class_without_the_interface_method_is_refused
    edit(SIG) { _1.sub("::Page, ::Section}", "::Page, ::Section, ::Shelf}") + "\nclass Shelf\nend\n" }
    edit(RUBY) { _1 + "\nclass Shelf\nend\n" }
    assert_refused("Article#title", "the implemented_by annotation of ::_Titled lists ::Shelf, which has no method title that ::_Titled declares")
  end

  def test_a_name_that_is_not_a_class_is_refused
    edit(SIG) { _1.sub("::Page, ::Section}", "::Page, section}") }
    assert_refused("Article#title", %(the implemented_by annotation of ::_Titled names "section", which is not a class name))
  end

  INCLUDERS = "%a{implemented_by_includers}"

  def test_the_includers_of_the_module_stand_in_for_a_list
    edit(SIG) { _1.sub(LIST, INCLUDERS) }
    status, lines, = tydy("rename", "Article#title", "label", "--write", fixture: FIXTURE)
    assert_equal 0, status, lines.inspect
    assert_includes file(RUBY), %("# " + label)
    assert_includes file(SIG), "interface _Titled\n  def label: () -> String\nend"
    assert_equal ["class Note\n  def title"], file(SIG).scan(/class \w+\n  def title/), file(SIG)
  end

  def test_an_includer_that_answers_with_another_method_is_refused
    edit(SIG) { _1.sub(LIST, INCLUDERS).sub("class Note\n", "class Note\n  include Headed\n") }
    edit(RUBY) { _1.sub("class Note\n", "class Note\n  include Headed\n") }
    assert_refused("Article#title",
      "the interface ::_Titled lists ::Page, ::Section, ::Note, and a call through it reaches ::Article#title, ::Section#title and also ::Note#title")
  end

  def test_an_includer_that_lacks_a_method_raises_as_before
    edit(SIG) { _1.sub(LIST, INCLUDERS) + "\nclass Shelf\n  include Headed\nend\n" }
    edit(RUBY) { _1 + "\nclass Shelf\n  include Headed\nend\n" }
    status, lines, = tydy("rename", "Article#title", "label", "--write", fixture: FIXTURE)
    assert_equal 0, status, lines.inspect
    assert_includes file(RUBY), %("# " + label)
    assert_includes file(SIG), "interface _Titled\n  def label: () -> String\nend"
  end

  def test_an_includer_that_answers_in_method_missing_is_refused
    edit(SIG) { _1.sub(LIST, INCLUDERS) + "\nclass Shelf\n  include Headed\n  def method_missing: (Symbol) -> String\nend\n" }
    edit(RUBY) { _1 + "\nclass Shelf\n  include Headed\n  def method_missing(name) = name.to_s\nend\n" }
    assert_refused("Article#title",
      "::Shelf may stand behind the interface ::_Titled, has no method title, and may answer it in its method_missing")
  end

  VIEW_TEST = <<~RBS
    module ActionView
      module TestCase
        module Behavior
          def method_missing: (Symbol) -> untyped
        end
      end
    end
    class Shelf
      include Headed
      include ActionView::TestCase::Behavior
    end
  RBS

  # An engine that is mounted with no `as:` answers by the name that the file
  # of its class shows, and a file that does not show it may give any.
  def test_a_mounted_engine_answers_by_the_name_that_its_gem_shows
    edit(SIG) { _1.sub(LIST, INCLUDERS) + "\n" + VIEW_TEST }
    plain = file(RUBY) + "\nclass Shelf\n  include Headed\n  include ActionView::TestCase::Behavior\nend\n"
    reason = "::Shelf may stand behind the interface ::_Titled, has no method title, and may answer it in its method_missing"
    Dir.mktmpdir do |gem|
      Tydy::Libraries.dirs = [gem]
      mount = lambda do |body, route: "mount Mail::Engine => \"/x\""|
        FileUtils.mkdir_p(File.join(gem, "lib"))
        File.write(File.join(gem, "lib/engine.rb"), "module Mail\n  class Engine < ::Rails::Engine\n    #{body}\n  end\nend\n")
        Tydy::Libraries.dirs = [gem]
        File.write(File.join(@copy, RUBY), "#{plain}#{route}\n")
      end
      ["", "isolate_namespace Mail", "engine_name \"post\"", "engine_name :post"].each do |body|
        mount.(body)
        status, lines, = tydy("refs", "Article#title", fixture: FIXTURE)
        assert_equal 0, status, [body, lines].inspect
      end
      ["isolate_namespace Title", "isolate_namespace(::Title)", "engine_name \"title\"", "engine_name NAME", "engine_name \"ti\" + \"tle\"", "railtie_name \"title\""].each do |body|
        mount.(body)
        assert_refused("Article#title", reason)
      end
      ["mount Other::Engine => \"/x\"", "mount Mail::App => \"/x\"", "mount app => \"/x\"", "Mail::Engine.engine_name \"title\"\nmount Mail::Engine => \"/x\""].each do |route|
        mount.("", route: route)
        assert_refused("Article#title", reason)
      end
    end
  ensure
    Tydy::Libraries.dirs = nil
  end

  def test_a_test_of_a_helper_answers_the_names_of_routes_alone
    edit(SIG) { _1.sub(LIST, INCLUDERS) + "\n" + VIEW_TEST }
    shelf = "\nclass Shelf\n  include Headed\n  include ActionView::TestCase::Behavior\nend\n"
    plain = file(RUBY)
    File.write(File.join(@copy, RUBY), plain + shelf)
    status, lines, = tydy("refs", "Article#title", fixture: FIXTURE)
    assert_equal 0, status, lines.inspect
    reason = "::Shelf may stand behind the interface ::_Titled, has no method title, and may answer it in its method_missing"
    ["mount Engine, at: \"/x\"", "mount Engine => \"/x\", as: :title", "mount Engine, at: \"/x\", as: name",
      "module ActionView::TestCase::Behavior\n  def method_missing(name) = name.to_s\nend"].each do |text|
      File.write(File.join(@copy, RUBY), plain + shelf + text + "\n")
      assert_refused("Article#title", reason)
    end
    File.write(File.join(@copy, RUBY), plain + shelf + "mount Engine, at: \"/x\", as: :desk\n")
    status, lines, = tydy("refs", "Article#title", fixture: FIXTURE)
    assert_equal 0, status, lines.inspect
    _, lines, = tydy("rename", "Article#title", "title_path", fixture: FIXTURE)
    assert_includes kind(lines, "blocker").map { _1["reason"] }, reason
  end

  def test_a_test_with_fixtures_answers_the_names_of_the_sets_alone
    edit(SIG) { _1.sub(LIST, INCLUDERS) + "\n" + VIEW_TEST.gsub("ActionView", "ActiveRecord").gsub("module TestCase\n    module Behavior", "module TestFixtures").sub("    end\n  end\nend\nclass", "  end\nend\nclass").gsub("TestCase::Behavior", "TestFixtures") }
    shelf = "\nclass Shelf\n  include Headed\n  include ActiveRecord::TestFixtures\nend\n"
    plain = file(RUBY)
    File.write(File.join(@copy, RUBY), plain + shelf)
    status, lines, = tydy("refs", "Article#title", fixture: FIXTURE)
    assert_equal 0, status, lines.inspect
    reason = "::Shelf may stand behind the interface ::_Titled, has no method title, and may answer it in its method_missing"
    FileUtils.mkdir_p(File.join(@copy, "test/fixtures/book"))
    { "test/fixtures/title.yml" => "title", "test/fixtures/book/title.yml" => "book_title" }.each do |path, name|
      File.write(File.join(@copy, path), "one: {}\n")
      _, lines, = tydy("rename", "Article#title", name == "title" ? "label" : name, fixture: FIXTURE)
      assert_includes kind(lines, "blocker").map { _1["reason"] }, reason, path
      File.delete(File.join(@copy, path))
    end
    File.write(File.join(@copy, RUBY), plain + shelf + "self.fixture_paths = [ENV[\"SETS\"]]\n")
    assert_refused("Article#title", reason)
  end

  def test_an_includer_that_lacks_another_method_of_the_interface_is_no_reason
    edit(SIG) { _1.sub(LIST, INCLUDERS).sub("interface _Titled\n", "interface _Titled\n  def pages: () -> Integer\n") + "\nclass Shelf\n  include Headed\n  def title: () -> String\n  def method_missing: (Symbol) -> String\nend\n" }
    edit(RUBY) { _1 + "\nclass Shelf\n  include Headed\n  def title = \"shelf\"\n  def method_missing(name) = name.to_s\nend\n" }
    assert_refused("Article#title",
      "the interface ::_Titled lists ::Page, ::Section, ::Shelf, and a call through it reaches ::Article#title, ::Section#title and also ::Shelf#title")
  end

  def test_an_includer_with_a_method_no_rbs_declares_is_refused
    edit(SIG) { _1.sub(LIST, INCLUDERS) + "\nclass Shelf\n  include Headed\nend\n" }
    edit(RUBY) { _1 + "\nclass Shelf\n  include Headed\n  def title = \"shelf\"\nend\n" }
    assert_refused("Article#title",
      "::Shelf may stand behind the interface ::_Titled, and the project's Ruby gives it a method title that no RBS declares")
  end

  def test_an_includer_that_has_the_new_name_alone_is_refused
    edit(SIG) { _1.sub(LIST, INCLUDERS) + "\nclass Shelf\n  include Headed\n  def label: () -> String\nend\n" }
    edit(RUBY) { _1 + "\nclass Shelf\n  include Headed\n  def label = \"shelf\"\nend\n" }
    assert_refused("Article#title", "::Shelf may stand behind the interface ::_Titled, has no method title, and answers label")
  end

  # A call on a Shelf raises, as on nil. So what is asked about the classes
  # of the family and about nil is asked about it too.
  SHELF = "\nclass Shelf\n  include Headed\nend\n"

  def with_shelf(ruby, rbs = "")
    @copy = nil
    edit(SIG) { _1.sub(LIST, INCLUDERS) + SHELF + rbs }
    edit(RUBY) { _1 + SHELF + ruby }
  end

  def test_the_name_read_from_the_exception_of_an_includer_is_refused
    with_shelf("begin\n  Shelf.new.heading\nrescue NameError => e\n  puts e.name\nend\n")
    _, lines, = tydy("rename", "Article#title", "label", "--write", fixture: FIXTURE)
    assert_match(/\A::Shelf may stand behind the interface and has no method title, and .*:\d+ may observe the name/, kind(lines, "blocker").map { _1["reason"] }.join("\n"))
  end

  def test_an_object_of_an_includer_that_gets_either_name_is_refused
    late = "\nmodule Late\n  def NAME: () -> String\nend\n"
    { "Shelf.new.extend(Late).heading" => "extend(Late) gives one object the NAME of ::Late",
      "s = Shelf.new; s.singleton_class.include(Late)" => "singleton_class.include(Late) gives one object the NAME of ::Late",
      "s = Shelf.new; def s.NAME = 1" => "def s.NAME gives one object a NAME of its own",
      "s = Shelf.new; s.instance_eval { def NAME = 1 }" => "s.instance_eval gives one object a NAME of its own",
      "s = Shelf.new; s.define_singleton_method(:NAME) { 1 }" => "define_singleton_method(:NAME) gives one object a NAME of its own" }.each do |text, reason|
      %w[label title].each do |name|
        with_shelf("module Late\n  def NAME = \"l\"\nend\n#{text}\n".gsub("NAME", name), late.sub("NAME", name))
        status, lines, = tydy("rename", "Article#title", "label", "--write", fixture: FIXTURE)
        assert_equal 1, status, "#{text} #{name}"
        assert_includes kind(lines, "blocker").map { _1["reason"] }.join("\n"), reason.gsub("NAME", name)
      end
    end
  end

  def test_a_class_below_an_includer_that_the_rbs_lacks_is_refused
    ["def title = \"low\"", "def label = \"low\"", "def method_missing(name) = name.to_s"].each do |body|
      with_shelf("class Low < Shelf\n  #{body}\nend\n")
      assert_refused("Article#title", "::Low may inherit from ::Shelf but is missing from its RBS descendants")
    end
  end

  def test_includers_of_no_module_are_refused
    edit(SIG) { _1.sub(LIST, INCLUDERS).sub("module Headed : _Titled", "module Headed : Article") + "\nclass Cover\n  def print: (_Titled) -> String\nend\n" }
    edit(RUBY) { _1 + "\nclass Cover\n  def print(headed) = headed.title\nend\n" }
    assert_refused("Article#title", "the implemented_by_includers annotation of ::_Titled names no class: no class of the RBS includes a module whose self type it is")
  end

  def test_a_list_beside_the_includers_is_refused
    edit(SIG) { _1.sub(LIST, "#{INCLUDERS} #{LIST}") }
    assert_refused("Article#title", "::_Titled has both an implemented_by and an implemented_by_includers annotation")
  end

  private

  def edit(path)
    copy(FIXTURE)
    full = File.join(@copy, path)
    File.write(full, yield(File.read(full)))
  end

  def assert_refused(method, reason)
    before = [file(RUBY), file(SIG)]
    status, lines, = tydy("rename", method, "label", "--write", fixture: FIXTURE)
    assert_equal 1, status, lines.inspect
    assert_includes kind(lines, "blocker").map { _1["reason"] }, reason
    assert_equal before, [file(RUBY), file(SIG)]
  end
end
