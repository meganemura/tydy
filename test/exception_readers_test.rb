# frozen_string_literal: true

require "open3"
require "rbconfig"
require_relative "test_helper"

# Which texts may read the selector of the NoMethodError that a nil raises.
class ExceptionReadersTest < Minitest::Test
  include FixtureProject

  SIG = <<~RBS
    class Refused < StandardError
      attr_reader code: Symbol
      attr_reader record: untyped
    end
    class Lost < Refused
    end
    module Shop
      class Closed < StandardError
      end
    end
    module Passing
    end
    module ActiveRecord
      class ActiveRecordError < StandardError
      end
      class RecordInvalid < ActiveRecordError
        attr_reader record: untyped
      end
    end
    module ActionView
      module Template
        class Error < StandardError
        end
      end
    end
  RBS
  SENDER = "def value(row, name) = row.public_send(name).name"
  CLASSES = "class Refused < StandardError\n  attr_reader :code\n  def initialize(code)\n    @code = code\n    super(code.to_s)\n  end\nend\n" \
    "class Lost < Refused\nend\nmodule Shop\n  class Closed < StandardError\n  end\nend\n"

  # Each handler takes no NoMethodError and asks for nothing that holds one.
  def test_a_handler_of_another_class
    [
      "begin\n  run\nrescue Refused => error\n  puts error.code\nend",
      "def call\n  run\nrescue Refused, Shop::Closed => error\n  puts error.message.inspect, error.class\nend",
      "begin\n  run\nrescue Lost => error\n  puts error.code, error.message\nend",
      "begin\n  run\nrescue ActiveRecord::RecordInvalid => invalid\n  puts invalid.record.errors, invalid.message\nend",
      "begin\n  run\nrescue ActionView::Template::Error => error\n  puts error.class\nend",
      "module Shop\n  LATE = [Closed, IOError, Refused].freeze\n  def self.call\n    run\n  rescue *LATE => error\n    puts error.class\n  end\nend"
    ].each { |text| assert_nil first(CLASSES, text), text }
  end

  def test_a_handler_that_may_take_or_hand_on_the_exception
    use = "puts error.code"
    {
      "a class above it" => "begin\n  run\nrescue StandardError => error\n  puts error.class\nend",
      "one class of the list" => "begin\n  run\nrescue Refused, NameError => error\n  puts error.class\nend",
      "no class" => "begin\n  run\nrescue => error\n  puts error.class\nend",
      "a module" => "begin\n  run\nrescue Passing => error\n  puts error.class\nend",
      "a class that no signature declares" => "begin\n  run\nrescue Unknown => error\n  puts error.class\nend",
      "a computed class" => "begin\n  run\nrescue pick(:Refused) => error\n  puts error.class\nend",
      "the exception goes to a method" => "begin\n  run\nrescue Refused => error\n  report(error)\nend",
      "the exception is kept" => "begin\n  run\nrescue Refused => error\n  @error = error\nend",
      "the exception leaves the handler" => "begin\n  run\nrescue Refused => error\n  error\nend",
      "the exception goes into a hash" => "begin\n  run\nrescue Refused => error\n  report(error:)\nend",
      "a reader in a block" => "begin\n  run\nrescue Refused => error\n  error.then { puts _1 }\nend",
      "a read after the handler" => "def call\n  begin\n    run\n  rescue Refused => error\n    nil\n  end\n  error\nend",
      "a write that gives the old value" => "def call\n  run\nrescue Refused => error\n  error ||= 1\nend",
      "its cause" => "begin\n  run\nrescue Refused => error\n  puts error.cause\nend",
      "its whole message" => "begin\n  run\nrescue Refused => error\n  puts error.full_message\nend",
      "its cause by a name in another file" => "begin\n  run\nrescue Refused => error\n  #{use}\nend\nputs %i[cause]",
      "the frame is handed on" => "begin\n  run\nrescue Refused => error\n  #{use}\n  report(binding)\nend",
      "the message of a library that passes one on" => "begin\n  run\nrescue ActionView::Template::Error => error\n  puts error.message\nend",
      "an instance variable" => "begin\n  run\nrescue Refused => @error\nend",
      "another constant of the name" => "Refused = NoMethodError\nbegin\n  run\nrescue Refused => error\n  puts error.class\nend",
      "a constant set by name" => "Object.const_set(:Refused, NoMethodError)\nbegin\n  run\nrescue Refused => error\n  puts error.class\nend",
      "a class that says what it takes" => "class Refused\n  def self.===(other) = true\nend\nbegin\n  run\nrescue Refused => error\n  puts error.class\nend",
      "a list that can grow" => "LATE = [Refused]\nbegin\n  run\nrescue *LATE => error\n  puts error.class\nend",
      "a list that holds one" => "LATE = [Refused, NoMethodError].freeze\nbegin\n  run\nrescue *LATE => error\n  puts error.class\nend",
      "a list with two writes" => "LATE = [Refused].freeze\nmodule Shop\n  LATE = [NameError].freeze\nend\nbegin\n  run\nrescue *LATE => error\n  puts error.class\nend",
      "a list set by name" => "LATE = [Refused].freeze\nShop.const_set(:LATE, [NameError])\nbegin\n  run\nrescue *LATE => error\n  puts error.class\nend",
      "a message of its own" => "class Refused\n  def message = \"\#{super} \#{$stdout.inspect}\"\nend\nbegin\n  run\nrescue Lost => error\n  puts error.message\nend",
      "a message of a class below" => "class Lost\n  def message = other\nend\nbegin\n  run\nrescue Refused => error\n  puts error.message\nend",
      "a message from a module" => "class Refused\n  include Passing\nend\nbegin\n  run\nrescue Lost => error\n  puts error.message\nend",
      "a computed definition" => "class Refused\n  NAMES.each { |name| define_method(name) { 1 } }\nend\nbegin\n  run\nrescue Refused => error\n  puts error.message\nend",
      "a reader that a macro of the project makes" => "module Passing\n  def marked(name) = class_eval(\"def \#{name} = other\")\nend\nclass Refused\n  extend Passing\n  marked :code\nend\nbegin\n  run\nrescue Refused => error\n  #{use}\nend",
      "a definition through a send" => "Refused.send(:define_method, \"mess\" + \"age\") { other }\nbegin\n  run\nrescue Refused => error\n  puts error.message\nend",
      "a definition in code made at run time" => "Refused.class_eval(\"def mess\" + \"age = other\")\nbegin\n  run\nrescue Refused => error\n  puts error.message\nend",
      "an alias in parts" => "PART = \"mess\"\nclass Refused\n  alias :\"\#{PART}age\" other\nend\nbegin\n  run\nrescue Refused => error\n  puts error.message\nend",
      "a def in place of the reader" => "class Refused\n  def code = other\nend\nbegin\n  run\nrescue Refused => error\n  #{use}\nend",
      "a reader of a class below" => "class Lost\n  def code = other\nend\nbegin\n  run\nrescue Refused => error\n  #{use}\nend",
      "a reader the class does not write" => "begin\n  run\nrescue Refused => error\n  puts error.record\nend"
    }.each { |label, text| assert_match(/\Atext\.rb:\d+\z/, first(CLASSES, text).to_s, label) }
  end

  def test_an_assertion_whose_exception_nobody_reads
    [
      "class CallTest\n  def test_call\n    assert_raises(NameError) { run }\n    puts 1\n  end\nend",
      "class CallTest\n  def test_call\n    assert_raises(StandardError) { run }\n  end\nend",
      "class CallTest\n  test \"call\" do\n    %w[a b].each do |name|\n      assert_raises(Refused, name) { run(name) }\n    end\n  end\nend",
      "class CallTest\n  test \"call\" do\n    error = assert_raises(Refused) { run }\n    puts error.code\n  end\nend"
    ].each { |text| assert_nil first(CLASSES, text), text }
  end

  def test_an_assertion_that_hands_the_exception_on
    {
      "its name" => "def test_call\n  assert_raises(NameError) { run }.name\nend",
      "a local of a class above" => "def test_call\n  error = assert_raises(NameError) { run }\n  puts error.class\nend",
      "no class" => "def test_call\n  error = assert_raises { run }\n  puts error.class\nend",
      "the value of a helper" => "def caught\n  assert_raises(NameError) { run }\nend",
      "the value of a block" => "def test_call\n  error = wrap { assert_raises(NameError) { run } }\nend",
      "the value of a list" => "def test_call\n  rows.each { assert_raises(NameError) { run } }\nend",
      "the value of a write" => "def caught\n  error = assert_raises(Refused) { run }\nend",
      "a condition" => "def test_call\n  puts 1 if assert_raises(NameError) { run }\n  nil\nend",
      "an assertion of the project" => "def assert_raises(*) = yield\ndef test_call\n  assert_raises(NameError) { run }\n  nil\nend",
      "a test of the project" => "def self.test(name) = puts(yield)\ntest(\"call\") { assert_raises(NameError) { run } }",
      "a receiver" => "def test_call\n  helper.assert_raises(NameError) { run }\n  nil\nend",
      "a block from elsewhere" => "def test_call(&run)\n  assert_raises(NameError, &run)\n  nil\nend"
    }.each { |label, text| assert_match(/\Atext\.rb:\d+\z/, first(CLASSES, text).to_s, label) }
  end

  # Each text gives `test`, `each` or the assertion a body of its own, or
  # reads what a test method gives.
  def test_an_assertion_whose_runner_the_project_may_write
    dropped = "class CallTest\n  test(\"call\") { assert_raises(NameError) { run } }\nend"
    assert_nil first(CLASSES, dropped)
    assert_nil first("#{CLASSES}\n#{SENDER}", dropped)
    {
      "an alias" => "class CallTest\n  class << self\n    alias test check\n  end\nend",
      "alias_method" => "CallTest.singleton_class.alias_method(:test, :check)",
      "alias_method with texts" => "CallTest.singleton_class.alias_method(\"test\", \"check\")",
      "a name in two parts" => "CallTest.singleton_class.alias_method(\"te\" \"st\", \"check\")",
      "define_method" => "CallTest.singleton_class.define_method(:test) { |name, &block| block.call.name }",
      "define_singleton_method" => "define_singleton_method(:test) { |name, &block| block.call.name }",
      "a send of a definer" => "CallTest.singleton_class.send(:define_method, :test) { |name, &block| block.call.name }",
      "a macro" => "def make(name) = define_method(name) { |*, &block| block.call.name }\nmake(:test)",
      "a macro that takes a text" => "def make(name) = define_method(name) { |*, &block| block.call.name }\nmake(\"test\")",
      "a string of code" => "CallTest.class_eval(\"def self.test(name) = yield.name\")",
      "a module" => "module Runs\n  def test(name) = yield.name\nend\nCallTest.extend(Runs)",
      "the assertion by another name" => "class CallTest\n  alias assert_raises keep\nend",
      "a name made at run time" => "def make(name) = define_method(name + \"t\") { |*, &block| block.call.name }",
      "a call of the test" => "CallTest.new.test_call.name",
      "a send of the test" => "CallTest.new.send(:test_call).name",
      "a method object" => "CallTest.new.method(\"test_call\").call.name",
      "a list of the tests" => "CallTest.instance_methods(false).each { |name| puts name }",
      "a send of any name" => "def call(name) = CallTest.new.public_send(name).name",
      "a send on self" => "module Again\n  def test_again(name)\n    puts send(name).name\n  end\nend"
    }.each { |label, text| assert_match(/\Atext\.rb:\d+\z/, first(CLASSES, "#{dropped}\n#{text}").to_s, label) }
  end

  # Code outside the tests sends names that no text shows, which reaches a
  # test method only where it is handed a test or the class of one.
  def test_a_test_that_reaches_a_send_of_any_name
    sender = "#{CLASSES}\n#{SENDER}"
    dropped = "class CallTest\n  test(\"call\") { assert_raises(NameError) { run } }\nend"
    assert_nil first(sender, dropped)
    assert_nil first(sender, "#{dropped}\nself.freeze")
    assert_nil first(sender, "#{dropped}\nclass Fake\n  def start = yield(self)\nend\nconfig.service = :test")
    assert_nil first(sender, "#{dropped}\nputs(\"caf\\xFF\") if false")
    {
      "the test itself" => "class CallTest\n  def setup = value(self, pick)\nend",
      "its class" => "class CallTest\n  def setup = value(self.class.new, pick)\nend",
      "a block on self" => "class CallTest\n  def setup = tap { |one| value(one, pick) }\nend",
      "the class by name" => "value(CallTest.new, %w[test call].join(\"_\"))",
      "the name of the class" => "value(Object.const_get(\"CallTest\").new, pick)"
    }.each { |label, text| assert_match(/\Atext\.rb:\d+\z/, first(sender, "#{dropped}\n#{text}").to_s, label) }
  end

  # The code outside gets the test with no `self` in the file of tests. Each
  # pair is a text outside and one beside the test.
  def test_a_test_that_code_outside_finds_by_itself
    dropped = "class CallTest\n  def test_call\n    assert_raises(NameError) { run }\n  end\nend"
    {
      "a module that the test includes" => ["module Keeper\n  def keep = value(self, pick)\nend", "class CallTest\n  include Keeper\nend"],
      "a class above" => ["class Base\n  def initialize = value(self, pick)\nend", "class CallTest < Base\nend"],
      "a class made by a call" => ["Base = Class.new { def setup = value(self, pick) }", "class CallTest < Base\nend"],
      "the hook of a module" => ["module Ext\n  def self.extended(one) = value(one, pick)\nend", "CallTest.new.extend(Ext)"],
      "the binding of a block" => ["def go(&block) = value(block.binding.receiver, pick)", "go { 1 }"],
      "a class of the library" => ["Minitest::Runnable.runnables.each { |one| value(one.new(pick), pick) }", ""],
      "every object" => ["class Object\n  def keep = value(self, pick)\nend", "class CallTest\n  def setup = keep\nend"],
      "a def at the top" => ["def keep = public_send(pick).name", "class CallTest\n  def setup = keep\nend"],
      "a class opened again" => ["", "class Checks\n  def setup = value(self, pick)\nend\nChecks = Class.new(Runs)"],
      "a block in a plain class" => ["", "class Hook\n  def self.inherited(one) = one.define_method(:setup) { value(self, pick) }\nend"]
    }.each do |label, (outside, beside)|
      assert_match(/\Atext\.rb:\d+\z/, first("#{CLASSES}\n#{SENDER}\n#{outside}", "#{dropped}\n#{beside}").to_s, label)
    end
    assert_nil first("#{CLASSES}\n#{SENDER}\nmodule Other\n  def keep = value(self, pick)\nend", "#{dropped}\nclass CallTest\n  include Helpers\nend")
    assert_nil first("#{CLASSES}\n#{SENDER}\nmodule Words\n  def shout(text) = text.upcase\nend", "#{dropped}\nclass CallTest\n  include Words\nend")
  end

  def test_an_assertion_in_an_each_that_the_project_may_write
    dropped = "class CallTest\n  def test_call\n    [1].each { assert_raises(NameError) { run } }\n  end\nend"
    assert_nil first(CLASSES, dropped)
    assert_nil first(CLASSES, "#{dropped}\ndef rows = @rows.to_enum(:each)")
    ["class Array\n  def each = yield(1).name\nend", "class Array\n  alias each visit\nend", "Array.define_method(:each) { |&block| block.call(1).name }"].each do |text|
      assert_match(/\Atext\.rb:\d+\z/, first(CLASSES, "#{dropped}\n#{text}").to_s, text)
    end
  end

  def test_a_test_method_whose_value_the_project_reads
    test = "class CallTest\n  def test_call\n    assert_raises(NameError) { run }\n  end\nend"
    ["CallTest.new.test_call.name", "class CallTest\n  def again = test_call.name\nend", "class CallTest\n  alias again test_call\nend", "CallTest.new.send(:\"test_#{"\#{kind}"}\").name"].each do |text|
      assert_match(/\Atext\.rb:\d+\z/, first(CLASSES, "#{test}\n#{text}").to_s, text)
    end
  end

  def test_a_computed_send_reads_the_exception_of_a_trace_event_alone
    send = "def read(event, name) = event.public_send(name)"
    assert_nil first(CLASSES, send)
    ["TracePoint", "Object.const_get(:TracePoint)", "Object.const_get(\"Trace\" \"Point\")", "pick.new(:raise) { |event| read(event, :x) }", "pick.public_send(:new, :raise) { |event| read(event, :x) }"].each do |text|
      assert first(CLASSES, "#{send}\n#{text}"), text
    end
    ["event.public_send(name) { run }", "event.send(*names)", "event.method(name)", "alias_method :other, name"].each do |text|
      assert first(CLASSES, text), text
    end
  end

  # The whole way, with the program run before and after.
  def test_the_rename_keeps_what_the_program_prints
    copy("nil_union")
    File.write(File.join(@copy, "sig/refused.rbs"), "class Refused < StandardError\n  attr_reader code: Symbol\nend\n")
    File.write(File.join(@copy, "lib/refused.rb"), <<~RUBY)
      class Refused < StandardError
        attr_reader :code

        def initialize(code)
          @code = code
          super(code.to_s)
        end
      end
    RUBY
    script = <<~RUBY
      class Empty < Shelf
        def owner = nil
      end
      begin
        begin
          Window.new.show(Empty.new)
        rescue NoMethodError
          raise Refused.new(:gone)
        end
      rescue Refused => error
        puts error.code, error.message, error.class
      end
    RUBY
    File.write(File.join(@copy, "run.rb"), script)
    before = run_program
    status, rows, = tydy("rename", "Owner#label", "title", "--strict", "--write", fixture: "nil_union")
    assert_equal 0, status, rows.inspect
    assert_includes file("lib/shelf.rb"), "shelf.owner.title"
    assert_equal "gone\ngone\nRefused\n", before
    assert_equal before, run_program
  end

  # `load` runs a file of any name, and a text may hold any bytes.
  def test_a_handler_in_a_file_with_no_ruby_name
    Dir.mktmpdir("tydy") do |dir|
      File.binwrite(File.join(dir, "text.rb"), "run\nputs \"\\xFF\", \"send \xFF\", :\"\\xFF\"\n".b)
      source = -> { Tydy::ExceptionReaders.new(Tydy::Source.new(dir, %w[text.rb]), hierarchy, nil).first("text.rb") }
      assert_nil source.call
      File.write(File.join(dir, "keep"), "begin\n  run\nrescue => error\n  puts error.name\nend\n")
      assert_equal "keep:3", source.call
    end
  end

  # Bundler's own handler sees only what activating Bundler raises.
  def test_the_binstub_that_bundler_wrote
    stub = File.read(File.expand_path("fixtures/binstub/bundle", __dir__))
    assert_nil beside("bin/bundle" => stub)
    assert_nil beside("bin/bundle" => stub.sub("../Gemfile", "../../gems.rb").sub("# this file is here", "# This one is here"))
    assert_equal "bin/bundle:100", beside("bin/bundle" => stub.sub("gem \"bundler\", bundler_requirement", "load \"text.rb\""))
    assert_equal "bin/bundle:100", beside("bin/bundle" => stub.sub("../Gemfile\"", "../\#{load \"text.rb\"}\""))
    assert_equal "bin/bundle:100", beside("bin/bundle" => stub, "lib/own.rb" => "module Kernel\n  def require(name) = run\nend\n")
    assert_equal "bin/bundle:100", beside("bin/bundle" => stub, "lib/own.rb" => "Kernel.define_method(ARGV.first) { run }\n")
  end

  # A template that nothing compiled is read by its tags, where they parse.
  def test_a_template_that_nothing_compiled
    page = "app/views/shops/_page.html.erb"
    assert_nil beside(page => "<%= button_to path, method: :delete do %>\n  send \\ it\n<% end %>\n")
    assert_nil beside(page => "<%# send(:method, name) %><%= title %>\n")
    {
      "a send of a computed name with a block" => "<%= send(name) { 1 } %>\n",
      "a selector with an escape" => "<%= send(\"assert\\x5fraises\") { run } %>\n",
      "a handler" => "<% begin %><%= run %><% rescue => error %><%= error.name %><% end %>\n",
      "a comment ahead of a tag on its line" => "<% # a note %><%= send(name) { 1 } %>\n",
      "tags that do not parse" => "<%= method( %>\n",
      "a tag that nothing closes" => "<%= method(:run)\n"
    }.each { |what, text| assert_match(/\A#{Regexp.escape(page)}/, beside(page => text).to_s, what) }
    assert_equal "app/views/shops/page.html.slim", beside("app/views/shops/page.html.slim" => "a href=path data-method=\"x\" method\n")
  end

  private

  # The first reader in a project of these files and one that only calls.
  def beside(files)
    Dir.mktmpdir("tydy") do |dir|
      files.merge("text.rb" => "run\n").each do |path, text|
        FileUtils.mkdir_p(File.dirname(File.join(dir, path)))
        File.write(File.join(dir, path), text)
      end
      Tydy::ExceptionReaders.new(Tydy::Source.new(dir, %w[text.rb]), hierarchy, nil).first("text.rb")
    end
  end

  def first(*texts)
    Dir.mktmpdir("tydy") do |dir|
      File.write(File.join(dir, "classes.rb"), texts.fetch(0))
      File.write(File.join(dir, "text.rb"), texts.fetch(1))
      assert Prism.parse(texts.fetch(1)).success?, texts.fetch(1)
      Tydy::ExceptionReaders.new(Tydy::Source.new(dir, %w[classes.rb text.rb]), hierarchy, nil).first("text.rb")
    end
  end

  def hierarchy
    @hierarchy ||= begin
      buffer = RBS::Buffer.new(name: Pathname("errors.rbs"), content: SIG)
      _, directives, decls = RBS::Parser.parse_signature(buffer)
      env = RBS::Environment.from_loader(RBS::EnvironmentLoader.new)
      env.add_source(RBS::Source::RBS.new(buffer, directives, decls))
      Tydy::Hierarchy.new(env.resolve_type_names, [], ".")
    end
  end

  def run_program
    out, status = Open3.capture2e(RbConfig.ruby, "-r", File.join(@copy, "lib/shelf.rb"), "-r", File.join(@copy, "lib/refused.rb"), File.join(@copy, "run.rb"))
    assert status.success?, out
    out
  end
end
