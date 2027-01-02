# frozen_string_literal: true

require_relative "test_helper"

# A call the checker refuses on a receiver that may be nil runs only on the
# other alternatives, since nil would raise. It reaches what they answer
# the name with, unless nil answers the name too.
class NilUnionTest < Minitest::Test
  include FixtureProject

  FIXTURE = "nil_union"
  SIG = "sig/shelf.rbs"
  RUBY = "lib/shelf.rb"

  def test_nullable_and_known_receivers_on_one_line
    edit(RUBY) { _1.sub("shelf.owner.label", "shelf.owner.label; Badge.new.label") }
    status, lines, = tydy("rename", "Owner#label", "title", "--write", fixture: FIXTURE)
    assert_equal 0, status, lines.inspect
    assert_includes file(RUBY), "shelf.owner.title; Badge.new.label"
  end

  def test_the_exception_hint_identifies_the_nullable_receiver
    { "shelf.owner.label" => "check why ::Shelf#owner can return nil before calling label",
      "who = shelf.owner; who.label" => "check whether who can be nil before calling label",
      "text = '茶'; shelf.owner.label" => "check why ::Shelf#owner can return nil before calling label",
      "shelf.owner\n      .label" => "check why ::Shelf#owner can return nil before calling label" }.each do |body, hint|
      edit(RUBY) do
        original(RUBY, fixture: FIXTURE).sub("shelf.owner.label", "#{body}\n  rescue NoMethodError => error\n    error.name.to_s")
      end
      before = [file(RUBY), file(SIG)]
      status, rows, = tydy("rename", "Owner#label", "title", "--strict", "--write", fixture: FIXTURE)
      assert_equal 1, status, rows.inspect
      assert_includes kind(rows, "blocker").first.fetch("fix"), hint
      assert_equal before, [file(RUBY), file(SIG)]
    end
  end

  def test_the_exception_exposes_the_selector
    ["rescue NoMethodError => error\n    error.name.to_s",
     "rescue => error\n    error.message",
     "rescue NameError\n    $!.to_s",
     "ensure\n    $!&.message"].each do |handler|
      edit(RUBY) { original(RUBY, fixture: FIXTURE).sub("shelf.owner.label", "shelf.owner.label\n  #{handler}") }
      before = [file(RUBY), file(SIG)]
      status, rows, = tydy("rename", "Owner#label", "title", "--strict", "--write", fixture: FIXTURE)
      assert_equal 1, status, rows.inspect
      assert kind(rows, "blocker").any? { _1["reason"].include?("may observe the name of label") }, rows.inspect
      assert_equal before, [file(RUBY), file(SIG)]
    end
  end

  def test_the_caller_can_catch_the_error_in_another_file
    ["::NoMethodError", "StandardError", "Exception", "KeyError, NameError", ""].each do |type|
      with_text("begin\n  Window.new.show(Shelf.new)\nrescue #{type} => error\n  puts error.name\nend")
      assert_refused("Owner#label", "title", "script/quiet.rb:3 may observe the name of label in the exception raised on nil")
    end
  end

  def test_a_caller_can_forward_the_error_through_an_alias
    ["Failure", "StandardError", "*[Failure]", "KeyError, Failure"].each do |type|
      with_text(<<~CODE)
        Failure = NoMethodError
        def report(error) = error.name.to_s
        begin
          Window.new.show(Shelf.new)
        rescue #{type} => error
          report(error)
        end
      CODE
      assert_refused("Owner#label", "title", "script/quiet.rb:5 may observe the name of label in the exception raised on nil")
    end
  end

  def test_an_enclosing_handler_can_pass_the_exception_to_another_method
    edit(RUBY) { _1.sub("shelf.owner.label", "shelf.owner.label\n  rescue Failure => error\n    report(error)") }
    assert_refused("Owner#label", "title", "lib/shelf.rb:29 may observe the name of label in the exception raised on nil")
  end

  def test_the_rescue_does_not_block_a_different_target
    edit(RUBY) { _1.sub("shelf.owner.label", "shelf.owner.label\n  rescue NameError => error\n    error.name.to_s") }
    status, rows, = tydy("rename", "Badge#label", "title", "--write", fixture: FIXTURE)
    assert_equal 0, status, rows.inspect
    assert_includes file(RUBY), "shelf.owner.label"
  end

  def test_a_template_can_observe_the_current_exception
    copy(FIXTURE)
    File.write(File.join(@copy, "report.erb"), "<%= $!.name %>")
    assert_refused("Owner#label", "title", "report.erb may observe the name of label in the exception raised on nil")
  end

  def test_an_exception_observer_can_read_the_name_without_a_rescue_binding
    [
      "TracePoint.new(:raise) { |event| report(event) }",
      "events.map(&:raised_exception)",
      'send(:"\x61ssert_raises", NameError) { Window.new.show(Shelf.new) }.name',
      "assert_raises(NoMethodError) { Window.new.show(Shelf.new) }.name",
      "send(:assert_raise, NameError) { Window.new.show(Shelf.new) }.name",
      "expect { Window.new.show(Shelf.new) }.to raise_error { |error| report(error) }"
    ].each do |reader|
      edit(RUBY) { original(RUBY, fixture: FIXTURE) + "class Check\n  def example\n    #{reader}\n  end\nend\n" }
      before = [file(RUBY), file(SIG)]
      status, lines, = tydy("rename", "Owner#label", "title", "--strict", "--write", fixture: FIXTURE)
      assert_equal 1, status, lines.inspect
      assert kind(lines, "blocker").any? { _1["reason"].include?("may observe the name of label") }, lines.inspect
      assert_equal before, [file(RUBY), file(SIG)]
    end
  end

  def test_a_template_can_observe_a_trace_event
    copy(FIXTURE)
    File.write(File.join(@copy, "report.erb"), "<%= event.raised_exception.name %>")
    assert_refused("Owner#label", "title", "report.erb may observe the name of label in the exception raised on nil")
  end

  def test_an_unrelated_template_escape_does_not_hide_the_handler_location
    with_text("begin\n  Window.new.show(Shelf.new)\nrescue => error\n  puts error.name\nend")
    File.write(File.join(@copy, "field.erb"), '<input pattern="\d+">')
    assert_refused("Owner#label", "title", "script/quiet.rb:3 may observe the name of label in the exception raised on nil")
  end

  def test_a_computed_assertion_name_is_not_a_literal_non_observer
    [
      'send("assert_" "raises", NoMethodError) { Window.new.show(Shelf.new) }.name',
      'public_send(["assert", "raises"].join("_"), NoMethodError) { Window.new.show(Shelf.new) }.name',
      'method("assert_" + "raises").call(NoMethodError) { Window.new.show(Shelf.new) }.name'
    ].each do |reader|
      with_text(reader)
      assert_refused("Owner#label", "title", "script/quiet.rb:1 may observe the name of label in the exception raised on nil")
    end
  end

  def test_an_alias_can_dispatch_a_computed_assertion
    ["alias invoke send", "alias_method :invoke, :send"].each do |definition|
      with_text(definition + "\n" + 'invoke("assert_" "raises", NoMethodError) { Window.new.show(Shelf.new) }.name')
      assert_refused("Owner#label", "title", "script/quiet.rb:1 may observe the name of label in the exception raised on nil")
    end
  end

  def test_adjacent_strings_in_a_template_can_name_an_assertion
    copy(FIXTURE)
    template = '<%= send("assert_" "raises", NoMethodError) { Window.new.show(Shelf.new) }.name %>'
    File.write(File.join(@copy, "report.erb"), template)
    assert_refused("Owner#label", "title", "report.erb may observe the name of label in the exception raised on nil")
  end

  def test_an_escaped_exception_assertion_in_a_template_keeps_the_original_name
    copy(FIXTURE)
    template = '<%= send(:"\x61ssert_raises", NoMethodError) { Window.new.show(Shelf.new) }.name %>'
    File.write(File.join(@copy, "report.erb"), template)
    before = [file(RUBY), file(SIG)]
    status, rows, = tydy("rename", "Owner#label", "title", "--strict", "--write", fixture: FIXTURE)
    assert_equal 1, status, rows.inspect
    assert_includes kind(rows, "blocker").map { _1["reason"] }, "report.erb may observe the name of label in the exception raised on nil"
    assert_equal before, [file(RUBY), file(SIG)]
  end

  def test_mentioning_an_assertion_in_a_comment_does_not_read_an_exception
    edit(RUBY) { _1 + "# TracePoint and assert_raises\n" }
    status, rows, = tydy("rename", "Owner#label", "title", "--strict", "--write", fixture: FIXTURE)
    assert_equal 0, status, rows.inspect
    assert_includes file(RUBY), "shelf.owner.title"
  end

  def test_a_fallback_without_the_exception_keeps_the_rename
    edit(RUBY) { _1.sub("shelf.owner.label", "shelf.owner.label\n  rescue NoMethodError\n    'none'") }
    status, rows, = tydy("rename", "Owner#label", "title", "--strict", "--write", fixture: FIXTURE)
    assert_equal 0, status, rows.inspect
    assert_includes file(RUBY), "shelf.owner.title"
  end

  def test_another_class_of_the_name_leaves_the_call
    status, lines, = tydy("rename", "Badge#label", "title", "--write", fixture: FIXTURE)
    assert_equal 0, status, lines.inspect
    assert_includes file(RUBY), "shelf.owner.label"
    assert_includes file(RUBY), "class Badge\n  def title"
  end

  def test_the_class_behind_the_nil_has_the_call_renamed
    status, lines, = tydy("rename", "Owner#label", "title", "--write", fixture: FIXTURE)
    assert_equal 0, status, lines.inspect
    assert_includes file(RUBY), "shelf.owner.title"
    assert_includes file(SIG), "class Owner\n  def title: () -> String"
    assert_includes file(RUBY), "class Badge\n  def label"
  end

  def test_an_alternative_without_the_name_keeps_the_refusal
    edit(RUBY) { _1.sub("shelf.owner.label", "shelf.crate.label") }
    assert_refused("Badge#label", "title", "the type checker could not resolve the call (no_method) on (::Owner | ::Crate | nil)")
  end

  def test_refs_points_at_the_missing_selector_even_after_another_call
    edit(RUBY) { _1.sub("shelf.owner.label", "shelf.crate.label") }
    _, rows, = tydy("refs", "Badge#label", fixture: FIXTURE)
    fix = kind(rows, "blocker").first.fetch("fix")
    assert_includes fix, "Ruby::NoMethod"
    assert_includes fix, "label"
  end

  def test_nil_with_its_own_method_missing_keeps_the_refusal
    edit(SIG) { _1 + "\nclass NilClass\n  def method_missing: (Symbol, *untyped) -> untyped\nend\n" }
    assert_refused("Badge#label", "title", "the type checker could not resolve the call (no_method) on (::Owner | nil)")
  end

  def test_a_new_name_nil_answers_is_refused
    assert_refused("Owner#label", "to_s",
      "the call runs on (::Owner | nil), and nil answers to_s, so after the rename a nil receiver would not raise")
  end

  # A generator writes an unsaved record as its class and an interface.
  # The object is one of the class, so the class answers the name.
  def test_an_intersection_with_an_interface_is_its_class
    edit(SIG) { fresh(_1, "def key: () -> nil") }
    status, lines, = tydy("rename", "Owner#label", "title", "--write", fixture: FIXTURE)
    assert_equal 0, status, lines.inspect
    assert_includes file(RUBY), "shelf.owner.title"
  end

  def test_an_interface_that_declares_the_name_keeps_the_refusal
    edit(SIG) { fresh(_1, "def label: () -> String") }
    assert_refused("Badge#label", "title", "the type checker could not resolve the call (no_method) on ((::Owner & ::Owner::_Fresh) | nil)")
  end

  # A file that no signature follows may give nil the new name.
  def test_a_text_that_makes_nil_answer_the_new_name
    { "class NilClass\n  def title = 1\nend" => 2, "def nil.title = 1" => 1, "module Kernel\n  attr_reader :title\nend" => 2, "nil.define_singleton_method(\"title\") { 1 }" => 1,
      "class Object\n  alias_method :title, :to_s\nend" => 2, "NilClass.define_method(:title) { 1 }" => 1 }.each do |text, line|
      with_text(text)
      assert_refused("Owner#label", "title",
        "the call runs on (::Owner | nil), and script/quiet.rb:#{line} may make nil answer title, so after the rename a nil receiver may not raise")
    end
  end

  # One that may give it any name says as little of the old one.
  def test_a_text_that_may_make_nil_answer_any_name
    ["class NilClass\n  def label = 1\nend", "class NilClass\n  def method_missing(name, *) = 1\nend", "class NilClass\n  include Quiet\nend", "NilClass.include(Quiet)",
     "[String, NilClass].each { |one| one.define_method(:title) { 1 } }", "open_class(NilClass)", "Quiet = NilClass", "class << nil\nend", "class NilClass\n  NAMES.each { |name| define_method(name) { 1 } }\nend",
     "include Quiet"].each do |text|
      with_text(text)
      assert_refused("Badge#label", "title", "the type checker could not resolve the call (no_method) on (::Owner | nil)")
    end
  end

  def test_a_top_level_include_points_to_the_text_that_may_give_nil_the_old_name
    with_text("# helper\ninclude Quiet")
    status, lines, = tydy("rename", "Owner#label", "title", "--write", fixture: FIXTURE)

    assert_equal 1, status, lines.inspect
    blocker = kind(lines, "blocker").find { _1["path"] == RUBY }
    assert_includes blocker.fetch("fix"), "script/quiet.rb:2 may make nil answer label"
    assert_equal original(RUBY, fixture: FIXTURE), file(RUBY)
    assert_equal original(SIG, fixture: FIXTURE), file(SIG)
  end

  def test_other_sources_of_nil_methods_are_listed_without_changing_the_refusal
    with_text("include Quiet\ninclude Unseen\nclass NilClass\n  def unrelated = 2\n  def label = 3\nend")
    status, lines, = tydy("rename", "Owner#label", "title", "--write", fixture: FIXTURE)
    assert_equal 1, status, lines.inspect
    fix = kind(lines, "blocker").find { _1["path"] == RUBY }.fetch("fix")
    assert_includes fix, "script/quiet.rb:1 may make nil answer label"
    assert_includes fix, "Also check script/quiet.rb:2, script/quiet.rb:5"
    refute_includes fix, "script/quiet.rb:4"
    assert_equal original(RUBY, fixture: FIXTURE), file(RUBY)
    assert_equal original(SIG, fixture: FIXTURE), file(SIG)
  end

  def test_many_sources_of_nil_methods_have_a_bounded_hint
    with_text("include Quiet, Aside\ninclude B\ninclude C\ninclude D\ninclude E\ninclude F")
    status, lines, = tydy("rename", "Owner#label", "title", fixture: FIXTURE)
    assert_equal 1, status, lines.inspect
    fix = kind(lines, "blocker").find { _1["path"] == RUBY }.fetch("fix")
    assert_includes fix, "Also check script/quiet.rb:2, script/quiet.rb:3, script/quiet.rb:4 and 2 more"
    refute_includes fix, "script/quiet.rb:5"
  end

  def test_a_text_that_only_reads_the_class_of_nil
    with_text("class NilClass\n  def other = 1\nend\nputs 1.is_a?(NilClass), NilClass.name\nclass Badge\n  attr_reader :title2\nend\ncase nil\nwhen NilClass then 1\nend\n")
    status, lines, = tydy("rename", "Owner#label", "title", "--write", fixture: FIXTURE)
    assert_equal 0, status, lines.inspect
  end

  # A script of an old Rails app starts with `include FileUtils`.
  def test_a_module_mixed_in_gives_nil_the_names_its_signatures_declare
    with_text("include FileUtils\nextend Quiet\nNilClass.extend(Quiet)\ninclude Shown\n")
    edit(SIG) { _1 + "\nmodule Shown\n  def caption: () -> String\n  private def title: () -> String\nend\n" }
    status, lines, = tydy("rename", "Owner#label", "title", fixture: FIXTURE)
    assert_equal 0, status, lines.inspect
    assert_refused("Owner#label", "caption",
      "the call runs on (::Owner | nil), and script/quiet.rb:4 may make nil answer caption, so after the rename a nil receiver may not raise")
  end

  def test_a_module_mixed_in_with_a_method_missing_gives_any_name
    with_text("include Shown\n")
    edit(SIG) { _1 + "\nmodule Shown\n  private def method_missing: (Symbol, *untyped) -> untyped\nend\n" }
    assert_refused("Badge#label", "title", "the type checker could not resolve the call (no_method) on (::Owner | nil)")
  end

  # A folder that the type checker does not read, such as one of benchmarks,
  # has no signatures. The text of such a module shows what it gives.
  def test_a_module_that_only_ruby_writes_gives_nil_the_names_its_text_shows
    timer = "module TimerSupport\n  LIMIT = 3\n  def run(*command) = system(*command)\n  def clock = run(\"date\")\n"
    with_text("#{timer}end\ninclude TimerSupport\nrun(\"ls\")\n")
    status, lines, = tydy("rename", "Owner#label", "title", fixture: FIXTURE)
    assert_equal 0, status, lines.inspect

    ["def title = 1", "private def title = 1", "attr_reader :title", "define_method(:title) { 1 }", "alias title clock", "alias_method :title, :clock", "def method_missing(name, *) = 1", "define_method(ENV[\"NAME\"]) { 1 }",
     "include Unseen", "extend Unseen", "def self.included(base) = base.define_method(:title) { 1 }", "def self.append_features(base) = base.attr_reader(:title)", "class_eval(\"def title = 1\")", "%i[title].each { |one| attr_reader one }",
     "def label = 1"].each do |line|
      with_text("#{timer}  #{line}\nend\ninclude TimerSupport\n")
      assert_equal 1, tydy("rename", "Owner#label", "title", fixture: FIXTURE).first, line
    end
    ["TimerSupport.define_method(:title) { 1 }", "module TimerSupport\n  def title = 1\nend", "Other = TimerSupport\nmodule Other\n  def title = 1\nend", "TimerSupport = Class.new", "Object.const_get(:TimerSupport).attr_reader(:title)",
     "[TimerSupport].each { |one| one.attr_reader(:title) }", "class Module\n  def included(base) = base.attr_reader(:title)\nend"].each do |text|
      with_text("#{timer}end\n#{text}\ninclude TimerSupport\n")
      assert_equal 1, tydy("rename", "Owner#label", "title", fixture: FIXTURE).first, text
    end
  end

  def test_a_module_that_a_library_may_write_too_gives_any_name
    gem = Dir.mktmpdir
    FileUtils.mkdir_p(File.join(gem, "lib"))
    File.write(File.join(gem, "lib/timer.rb"), "module TimerSupport\n  def title = 1\nend\n")
    Tydy::Libraries.dirs = [gem]
    with_text("module TimerSupport\n  def clock = 1\nend\ninclude TimerSupport\n")
    assert_equal 1, tydy("rename", "Owner#label", "title", fixture: FIXTURE).first
  ensure
    Tydy::Libraries.dirs = nil
    FileUtils.rm_rf(gem)
  end

  def test_the_included_hook_can_add_a_second_module_to_object
    edit(RUBY) do |text|
      text + <<~RUBY
        module Labels
          def label = "fallback"
        end
        module Shown
          def self.included(base) = base.include(Labels)
        end
        include Shown
      RUBY
    end
    edit(SIG) do |text|
      text + <<~RBS
        module Labels
          def label: () -> String
        end
        module Shown
          def self.included: (untyped) -> untyped
        end
      RBS
    end
    assert_refused("Owner#label", "title", "the type checker could not resolve the call (no_method) on (::Owner | nil)")
  end

  def test_a_hook_written_only_in_the_project_can_add_the_new_name
    with_text("module Shown\n  def self.prepended(base) = base.include(Other)\nend\nObject.prepend(Shown)\n")
    edit(SIG) { _1 + "\nmodule Shown\nend\n" }
    assert_refused("Owner#label", "title", "the type checker could not resolve the call (no_method) on (::Owner | nil)")
  end

  def test_nil_can_be_extended_again_in_an_extended_hook
    with_text("module Shown\n  def self.extended(base) = base.extend(Other)\nend\nnil.extend(Shown)\n")
    edit(SIG) { _1 + "\nmodule Shown\nend\n" }
    assert_refused("Owner#label", "title", "the type checker could not resolve the call (no_method) on (::Owner | nil)")
  end

  def test_a_module_can_inherit_the_hook_from_module
    [
      'class Module; define_method(:included) { |base| base.include(Labels) if self == Shown }; end',
      'class Module; define_method(:"includ\x65d") { |base| base.include(Labels) if self == Shown }; end',
      'class Module; def notice(base) = (base.include(Labels) if self == Shown); alias included notice; end',
      'module Notify; def included(base) = (base.include(Labels) if self == Shown); end; Module.prepend(Notify)'
    ].each do |definition|
      edit(RUBY) do
        original(RUBY, fixture: FIXTURE) + "\nmodule Labels; def label = 'fallback'; end\nmodule Shown; end\n#{definition}\ninclude Shown\n"
      end
      edit(SIG) { original(SIG, fixture: FIXTURE) + "\nmodule Labels\n  def label: () -> String\nend\nmodule Shown\nend\n" }
      assert_refused("Owner#label", "title", "the type checker could not resolve the call (no_method) on (::Owner | nil)")
    end
  end

  def test_include_does_not_run_the_prepend_hooks
    with_text("module Shown\n  def self.prepended(base) = base.include(Other)\nend\ninclude Shown\n")
    edit(SIG) { _1 + "\nmodule Shown\n  def self.prepended: (untyped) -> untyped\nend\n" }
    status, lines, = tydy("rename", "Owner#label", "title", "--write", fixture: FIXTURE)
    assert_equal 0, status, lines.inspect
    assert_includes file(RUBY), "shelf.owner.title"
  end

  def test_an_empty_notification_does_not_add_any_methods
    with_text("module Shown\n  def self.included(base) = nil\nend\ninclude Shown\n")
    edit(SIG) { _1 + "\nmodule Shown\n  def self.included: (untyped) -> untyped\nend\n" }
    status, lines, = tydy("rename", "Owner#label", "title", "--write", fixture: FIXTURE)
    assert_equal 0, status, lines.inspect
    assert_includes file(RUBY), "shelf.owner.title"
  end

  def test_an_included_hook_ending_in_nil_can_still_change_object
    with_text("module Shown\n  def self.included(base); base.include(Other); nil; end\nend\ninclude Shown\n")
    edit(SIG) { _1 + "\nmodule Shown\n  def self.included: (untyped) -> untyped\nend\n" }
    assert_refused("Owner#label", "title", "the type checker could not resolve the call (no_method) on (::Owner | nil)")
  end

  HOOKED = "module Labels\n  def title = 'fallback'\nend\nmodule Inner\n  def self.included(base) = base.include(Labels)\nend\n"
  HOOKED_SIG = "\nmodule Labels\n  def title: () -> String\nend\nmodule Inner\n  def self.included: (untyped) -> untyped\nend\nmodule Aside\nend\nmodule Shown\nend\nmodule Web\n  module Shown\n  end\nend\n"

  # Each text gives nil a title through a hook that the signature of Shown
  # does not show. Every line that adds the hook is named.
  def test_a_hook_that_reaches_the_module_by_another_way
    { "module Shown\n  include Inner\nend" => 5, "module Aside\n  def self.extended(mod) = mod.define_singleton_method(:included) { |base| base.include(Labels) }\nend\nmodule Shown\n  extend Aside\nend" => 8,
      "Shown = Module.new do\n  def self.included(base) = base.include(Labels)\nend" => 7,
      "module Shown; end\nShown.class_eval do\n  def self.included(base) = base.include(Labels)\nend" => 8,
      "module Shown; end\nOther = Shown\ndef Other.included(base) = base.include(Labels)" => 8,
      "module Shown; end\ndef Shown.included(base) = base.include(Labels)" => 8,
      "module Shown; end\n[Shown].each { |one| one.define_singleton_method(:included) { |base| base.include(Labels) } }" => 8,
      "module Shown; end\nObject.const_get(:Shown).define_singleton_method(:included) { |base| base.include(Labels) }" => 8,
      "module Shown\n  me = self\n  me.define_singleton_method(:included) { |base| base.include(Labels) }\nend" => 8,
      "module Shown\n  def self.method_added(name) = Object.include(Labels)\n  def other = 1\nend" => 8,
      "module Shown\n  def included(base) = base.include(Labels)\n  extend self\nend" => 8,
      "def hooked = define_singleton_method(:included) { |base| base.include(Labels) }\nmodule Shown\n  hooked\nend" => 9,
      "module Shown\n  class << self\n    def included(base) = base.include(Labels)\n  end\nend" => 9,
      "Shown ||= Module.new { def self.included(base) = base.include(Labels) }" => 7,
      "Shown, LIMIT = Module.new { def self.included(base) = base.include(Labels) }, 1" => 7,
      "def add(mod) = mod.define_singleton_method(:included) { |base| base.include(Labels) }\nmodule Shown\n  1.times { add(self) }\nend" => 9,
      "module Shown; end\ndef Shown.install = define_singleton_method(:included) { |base| base.include(Labels) }\nShown.install" => 8,
      "module Aside\n  def notice(base) = base.include(Labels)\n  alias included notice\nend\nmodule Shown\n  extend Aside\nend" => 9,
      "module Aside\n  def setup = define_singleton_method(:included) { |base| base.include(Labels) }\nend\nmodule Shown\n  extend Aside\n  setup\nend" => 12,
      "module Shown\n  module_function\n  def install = add(self)\nend" => 9,
      "module Shown\n  def install = add(self)\n  extend self\nend" => 8,
      "module Aside\n  def install = yield(self)\nend\nmodule Shown\n  extend Aside\nend" => 8,
      "module Aside\n  def install = hooked\nend\nmodule Shown\n  extend Aside\nend" => 8,
      "module Aside\n  def self.included(base) = base.define_method(:included) { |one| one.include(Labels) }\nend\nmodule Shown\n  class << self\n    include Aside\n  end\nend" => 8,
      "module Shown\n  def self.extended(mod) = mod.define_singleton_method(:included) { |base| base.include(Labels) }\n  extend self\nend" => 8,
      "module Aside\n  def install = add(self)\nend\nmodule Shown\n  include Aside\n  extend self\nend" => 8,
      "module Shown\n  extend self\n  def setup = method(:define_method).call(:included) { |base| base.include(Labels) }\nend" => 9,
      "module Web\n  module Shown\n    def self.included(base) = base.include(Labels)\n  end\n  Object.include(Shown)\nend" => 9,
      "class Web::Boot\n  def self.run = Object.include(Shown)\nend\nmodule Web\n  module Shown\n  end\nend\nmodule Shown\n  def self.included(base) = base.include(Labels)\nend" => 15,
      "module Shown; end\nShown.send(:define_singleton_method, :included) { |base| base.include(Labels) }" => 8,
      "module Aside\n  def included(base) = base.include(Labels)\nend\nclass Module\n  prepend Aside\nend\nmodule Shown; end" => 8 }.each do |text, line|
      with_text(HOOKED + text + "\ninclude Shown\n")
      edit(SIG) { original(SIG, fixture: FIXTURE) + HOOKED_SIG }
      status, lines, = tydy("rename", "Owner#label", "title", fixture: FIXTURE)
      assert_equal 1, status, text
      assert_includes kind(lines, "blocker").map { _1["fix"] }.join, "script/quiet.rb:#{line} may make nil answer label", text
    end
  end

  def test_a_method_that_the_signature_of_the_module_leaves_out
    with_text("module Shown\n  def title = 1\nend\ninclude Shown\n")
    edit(SIG) { _1 + "\nmodule Shown\nend\n" }
    assert_refused("Owner#label", "title",
      "the call runs on (::Owner | nil), and script/quiet.rb:4 may make nil answer title, so after the rename a nil receiver may not raise")
  end

  # None of these can give FileUtils or Shown a hook.
  def test_a_text_that_has_nothing_to_do_with_the_module
    ["class Sums\n  %w[a b].each { |n| define_method(\"\#{n}_total\") { 1 } }\nend", "OPTIONS = { included: true }", "puts Module === 1, Module.nesting, [Class, Module].include?(1.class)", "module Shown\n  include Empty\nend",
     "module Notes\n  def self.included(base) = base.extend(ClassMethods)\n  module ClassMethods; end\nend",
     "class Module\n  def notes = 1\nend", "allow(FileUtils).to receive(:rm_f)", "%w[a].each(&FileUtils.method(:rm_f))", "module Web\n  module Shown\n    def self.included(base) = base.extend(Hash)\n  end\nend",
     "module Shown\n  def size(one, text) = [[one].map(&method(:size)), send(:size, text), public_send(one, text), text.to_s.send(:define_method, :one), one.send(:eval, '1'), binding]\nend", "module Ast\n  class Module\n    child :name, :body\n  end\nend",
     "module Shown\n  def size = warn(self)\n  def add(list) = list.push(self, hooked)\nend", "Quiet = Module.new { def other = 1 }",
     "module Shown\n  LIMIT = 1\n  attr_reader :size\n  private def other(list) = list.map { format('%d', _1) }\n  module_function\n  def more = Shown.size\nend", "module Aside\n  def self.included(base) = base.extend(self)\nend\nmodule Shown\n  extend Aside\nend"].each do |text|
      with_text("require 'fileutils'\nmodule Empty\n  def self.included(base) = nil\nend\ninclude FileUtils\nrm_f 'a'\nFileUtils.rm_f('b')\n#{text}\ninclude Shown\n")
      edit(SIG) { original(SIG, fixture: FIXTURE) + "\nmodule Aside\nend\nmodule Empty\n  def self.included: (untyped) -> untyped\nend\nmodule Shown\n  include Empty\n  def self?.size: (*untyped) -> Integer\nend\nmodule Web\n  module Shown\n  end\nend\n" }
      status, lines, = tydy("rename", "Owner#label", "title", fixture: FIXTURE)
      assert_equal 0, status, "#{text}\n#{lines.inspect}"
    end
  end

  private

  def fresh(text, member)
    text.sub("def owner: () -> Owner?", "def owner: () -> ((Owner & Owner::_Fresh) | nil)")
        .sub("class Owner\n", "class Owner\n  interface _Fresh\n    #{member}\n  end\n\n")
  end

  RELEASE = "#!/usr/bin/env ruby\nrequire \"yaml\"\ninclude Quiet::DSL\n"

  # `bin/release` runs in a process of its own, so what it mixes into Object
  # is not there when the project's code runs.
  def release(script = RELEASE, others = {})
    copy(FIXTURE)
    { "bin/release" => script, **others }.each do |path, text|
      FileUtils.mkdir_p(File.dirname(File.join(@copy, path)))
      File.write(File.join(@copy, path), text)
    end
    tydy("rename", "Owner#label", "title", fixture: FIXTURE).first
  end

  public

  def test_a_script_that_never_runs_with_the_project_gives_nil_nothing
    assert_equal 0, release
    assert_equal 0, release(RELEASE, "README.md" => "Run bin/release.", ".github/workflows/a.yml" => "run: bin/release", "lib/tasks.rake" => "load Rails.root.join(\"db/seeds.rb\")")
  end

  def test_a_script_that_may_run_with_the_project_counts
    { "names a file" => "require_relative \"../lib/shelf\"\n", "names a file by its folder" => "system \"ruby lib/shelf.rb\"\n", "names a class" => "puts Owner\n", "names a class in a string" => "`rails runner 'Owner.first'`\n",
      "computes a path" => "load ARGV[0]\n", "sends a computed name" => "public_send(ARGV[0])\n", "looks into folders" => "Dir[\"*\"].each { puts _1 }\n",
      "takes a constant by its name" => "Object.const_get(ARGV[0])\n", "has the path of its folder" => "puts __dir__\n" }.each do |what, line|
      assert_equal 1, release(RELEASE + line), what
    end
    assert_equal 1, release(RELEASE.sub("ruby", "ruby -Ilib")), "an option of Ruby may load a file"
  end

  def test_a_script_that_another_file_spells_counts
    { "lib/run.rb" => "load \"bin/release\"\n", "lib/join.rb" => "load File.join(\"bin\", \"release\")\n", "lib/all.rb" => "Dir[\"bin/*\"].each { |one| eval(File.read(one)) }\n", "lib/any.rb" => "load ENV[\"FILE\"]\n",
      "config/run.yml" => "script: bin/release\n", "app/views/a.html.erb" => "<% load \"bin/release\" %>\n" }.each do |path, text|
      assert_equal 1, release(RELEASE, path => text), path
      FileUtils.rm(File.join(@copy, path))
    end
  end

  # A test may load one script by its path. It spells the script it runs, so
  # every other script still runs alone.
  def test_a_load_of_a_script_that_the_text_names
    ["load Rails.root.join(\"script/reset\").to_s\n", "load File.join(ROOT, \"script\", \"reset\")\n", "load File.expand_path(\"../script/reset\", __dir__)\n", "load \"\#{ROOT}/script/reset\"\n"].each do |line|
      assert_equal 0, release(RELEASE, "lib/run.rb" => line), line
      assert_equal 1, release(RELEASE, "lib/run.rb" => line.sub("script/reset", "bin/release").sub('"script", "reset"', '"bin", "release"')), line
    end
    ["load Rails.root.join(\"bin\", name).to_s\n", "load \"\#{ROOT}/bin/\#{name}\"\n", "load \"bin/re\" \"lease\"\n", "load \"bin/\#{one}lease\"\n", "load File.join(\"bin/release\", \"..\", \"release/.\")\n", "load \"bin/\" + \"release\"\n",
     "load Rails.root.join(\"script/reset\").sub(\"reset\", name).to_s\n", "load names.join(\"script/reset\")\n", "load path.expand_path(\"script/reset\")\n"].each do |line|
      assert_equal 1, release(RELEASE, "lib/run.rb" => line), line
    end
  end

  # The script's own calls still run with what it mixes in.
  def test_a_call_in_the_script_itself_counts
    texts = { "bin/release" => RELEASE, "lib/a.rb" => "class A; end\n" }
    Dir.mktmpdir do |dir|
      texts.each { |path, text| FileUtils.mkdir_p(File.dirname(File.join(dir, path))) && File.write(File.join(dir, path), text) }
      hierarchy = Class.new do
        def modules_named(*) = []
        def module_names(*) = nil
      end.new
      found = Tydy::NilTexts.new(Tydy::Source.new(dir, texts.keys), hierarchy)

      assert_nil found.answers("label", "lib/a.rb")
      assert_equal "bin/release:3", found.answers("label", "bin/release")
    end
  end

  private

  def with_text(text)
    copy(FIXTURE)
    full = File.join(@copy, "script/quiet.rb")
    FileUtils.mkdir_p(File.dirname(full))
    File.write(full, text + "\n")
  end

  def edit(path)
    copy(FIXTURE)
    full = File.join(@copy, path)
    File.write(full, yield(File.read(full)))
  end

  def assert_refused(method, name, reason)
    copy(FIXTURE) unless @copy
    before = [file(RUBY), file(SIG)]
    status, lines, = tydy("rename", method, name, "--write", fixture: FIXTURE)
    assert_equal 1, status, lines.inspect
    assert_includes kind(lines, "blocker").map { _1["reason"] }, reason
    assert_equal before, [file(RUBY), file(SIG)]
  end
end
