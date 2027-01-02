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
    class CallTest
      def with_shop: (?untyped) ?{ (?) -> untyped } -> untyped
    end
    class LowTest < CallTest
      def with_shop: (?untyped) ?{ (?) -> untyped } -> untyped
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

  # A test that two threads fill a list of errors in.
  GATHERED = "def test_call\n  errors = []\n  Thread.new do\n    run\n  rescue => error\n    LOCK.synchronize { errors << error }\n  end.join\n  assert_empty errors, -> { errors.map(&:full_message).join }\nend"

  # Each handler gives the exception to a person alone.
  def test_a_handler_that_only_reports
    {
      "the log" => "begin\n  run\nrescue => error\n  Rails.logger.error \"failed: \#{error.class} \#{error.message}\"\n  nil\nend",
      "the log, a text alone" => "def call\n  run\nrescue Exception => error\n  Rails.logger.warn error.message\n  raise\nend",
      "the log, a shorter text" => "def call\n  run\nrescue => error\n  Rails.logger.warn(error.message.lines.first)\nend",
      "Sentry" => "def call\n  run\nrescue => error\n  Sentry.capture_exception(error, extra: { id: 1 })\n  nil\nend",
      "both" => "def call\n  run\nrescue => error\n  Sentry.capture_exception error\n  Rails.logger.error { 1 }\n  Rails.logger.error \"a \#{error}\"\n  nil\nend",
      "a double of another level" => "def call\n  run\nrescue => error\n  Rails.logger.error error.message\nend\nRails.logger.expects(:warn)",
      "the text of a failed test" => GATHERED
    }.each do |what, text|
      readers("", text) do |readers|
        assert_nil readers.first("text.rb"), what
        assert_equal 1, readers.reported.size, what
      end
    end
  end

  # A nil raises a NoMethodError under either name.
  def test_a_handler_that_asks_for_the_class_alone
    text = "def call\n  run\nrescue => error\n  raise if error.class == TypeError\n  Rails.logger.warn \"failed: \#{error.class.name}\"\n  error.class\nend\nRails.logger.expects(:warn)"
    readers("", text) do |readers|
      assert_nil readers.first("text.rb")
      assert_empty readers.reported
    end
    ["class Refused\n  def class = keep(message)\nend", "class Exception\n  alias class name\nend", "class NameError\n  include Passing\nend",
      "NoMethodError.prepend(Passing)", "Exception.define_method(:class) { message }"].each { |other| assert first(other, text), other }
    assert first("def other = puts($stdin.cause)", text)
  end

  def test_a_handler_that_does_more_than_report
    {
      "gives the message" => "def call\n  run\nrescue => error\n  error.message\nend",
      "gives the event" => "def call\n  run\nrescue => error\n  Sentry.capture_exception(error)\nend",
      "branches on the message" => "def call\n  run\nrescue => error\n  Rails.logger.error error.message if error.message.include?(\"name\")\nend",
      "asks for the name" => "def call\n  run\nrescue => error\n  Rails.logger.error error.name\nend",
      "keeps it" => "def call\n  run\nrescue => error\n  @error = error\n  Rails.logger.error error.message\nend",
      "another logger" => "def call\n  run\nrescue => error\n  logger.error error.message\nend",
      "another constant" => "def call\n  run\nrescue => error\n  Shop::Rails.logger.error error.message\nend",
      "a write in the text" => "def call\n  run\nrescue => error\n  Rails.logger.error \"a \#{@text = error.message}\"\nend",
      "two statements in the text" => "def call\n  run\nrescue => error\n  Rails.logger.error \"a \#{$a = 1; error.message}\"\nend",
      "a block that reads it" => "def call\n  run\nrescue => error\n  Rails.logger.error { error.message }\nend",
      "a computed level" => "def call\n  run\nrescue => error\n  Rails.logger.add(3, error.message)\nend",
      "a call with a block" => "def call\n  run\nrescue => error\n  Rails.logger.error(error.message) { puts error }\nend",
      "extra data of the report" => "def call\n  run\nrescue => error\n  Sentry.capture_exception(error, extra: keep(error))\n  nil\nend",
      "a read after the handler" => "def call\n  begin\n    run\n  rescue => error\n    Rails.logger.error error.message\n  end\n  error\nend",
      "an instance variable" => "def call\n  run\nrescue => @error\n  Rails.logger.error \"a\"\nend",
      "nothing" => "def call\n  run\nrescue => error\n  binding\nend"
    }.each { |what, text| assert first("", text), what }
  end

  def test_a_report_that_the_project_reads_back
    log = "def call\n  run\nrescue => error\n  Rails.logger.error error.message\nend"
    sentry = "def call\n  run\nrescue => error\n  Sentry.capture_exception(error)\n  nil\nend"
    {
      "a logger of its own" => [log, "Rails.logger = Logger.new(io)"], "one more output" => [log, "Rails.logger.broadcast_to(other)"],
      "an expectation" => [log, "Rails.logger.expects(:error).with { |text| text.include?(\"name\") }"], "a stub" => [log, "Rails.logger.stubs(:error)"],
      "the logger handed on" => [log, "Probe.new(Rails.logger)"], "the logger kept" => [log, "LOG = Rails.logger"], "its output" => [log, "Rails.logger.instance_variable_get(:@logdev)"],
      "a formatter" => [log, "Rails.logger.formatter = Mine.new"], "the class opened" => [log, "class Logger\n  def error(text) = keep(text)\nend"],
      "a module put ahead" => [log, "Logger.prepend(Mine)"], "one put ahead by a send" => [log, "ActiveSupport::BroadcastLogger.send(:include, Mine)"],
      "a def on it" => [log, "def (Rails.logger).error(text) = keep(text)"], "another Rails" => [log, "Rails = Mine"], "a def on Rails" => [log, "def Rails.logger = Mine"],
      "a cause that is read" => [log, "def other = puts($stdin.cause)"],
      "its file" => [log, "File.read(\"log/production.log\")"], "its file of the environment" => [log, "File.read(Rails.root.join(\"log/\#{Rails.env}.log\"))"],
      "a logger that the project writes" => [log, "config.logger = Mine.new"], "a logger with an output of its own" => [log, "io = pipe\nconfig.logger = Logger.new(io)"],
      "a logger that code gives" => [log, "config.logger = made"], "a formatter that reads" => [log, "class Mine < Logger::Formatter\n  def call(*) = keep(super)\nend\nconfig.logger = Logger.new(STDOUT).tap { |one| one.formatter = Mine.new }"],
      "a formatter with no class" => [log, "config.log_formatter = ->(*line) { keep(line) }"], "a double that a name may meet" => [log, "Rails.logger.expects(:error).with(regexp_matches(/name/))"],
      "a double with a pattern" => [log, "Rails.logger.expects(:error).with(regexp_matches(/: .*name/))"],
      "a hook of Sentry" => [sentry, "Sentry.init { |config| config.before_send = ->(event, hint) { keep(hint) } }"],
      "the last event" => [sentry, "def other = Sentry.last_event_id"], "a hook by a send" => [sentry, "Sentry.init { |config| config.send(:before_send=, Mine) }"],
      "Sentry opened" => [sentry, "module Sentry\n  def self.capture_exception(error) = keep(error)\nend"], "a double of Sentry" => [sentry, "Sentry.expects(:capture_exception)"],
      "a transport" => [sentry, "Sentry.init { |config| config.transport.transport_class = Mine }"]
    }.each { |what, (text, other)| assert first(other, text), what }
  end

  def test_a_logger_whose_lines_no_code_reads
    log = "def call\n  run\nrescue => error\n  Rails.logger.error error.message\nend"
    [
      "class Mine < ::Logger::Formatter\n  KEY = /key-\\w+/\n  def call(severity, time, name, text)\n    scrub(super)\n  end\n\n  private\n    def scrub(line)\n      line.gsub(KEY, \"key\")\n    end\nend\n" \
        "config.logger = ActiveSupport::Logger.new(STDOUT)\n  .tap { |one| one.formatter = Mine.new }.then { |one| ActiveSupport::TaggedLogging.new(one) }",
      "Rails.logger.expects(:error).with(regexp_matches(/Errno::EPIPE/))", "require \"logger\"", "broadcast_to room, name: 1", "File.read(\"tmp/server.log\")"
    ].each { |other| assert_nil first(other, log), other }
  end

  # A command's own file, which ends in no `.rb`.
  def test_a_command_that_prints_the_exception
    command = "#!/usr/bin/env ruby\nObject.const_get(:Shop)\nbegin\n  run\nrescue => error\n  puts \"failed: \#{error.message}\"\nend\n"
    assert_nil beside("script/mend" => command)
    assert_nil beside("script/mend" => command, "more.rb" => "assert_output(\"a\") { run }\n")
    {
      "a file that runs it" => "puts `script/mend`.size, \"script/mend\"", "a load of each" => "Dir[\"script/*\"].each { load _1 }"
    }.each { |what, text| assert_equal "script/mend:5", beside("script/mend" => command, "more.rb" => "#{text}\n"), what }
    assert_equal "script/mend:5", beside("script/mend" => "#{command}def puts(text) = keep(text)\n")
    printed = "def call\n  run\nrescue => error\n  puts error.message\nend\n"
    assert_nil beside("printed.rb" => printed)
    ["capture_io { call }", "assert_output(\"a\") { call }", "$stdout = io", "$stdout.reopen(io)", "capture(:stdout) { call }"].each { |text| assert beside("printed.rb" => printed, "more.rb" => "#{text}\n"), text }
  end

  # The text of a NoMethodError holds the name between quotes, so no literal
  # with one of these characters meets it.
  def test_a_question_that_every_name_answers_alike
    handler = ->(line) { "def call\n  run\nrescue => error\n  #{line}\nend" }
    ["raise error", "raise unless error.message.include?(\"* is no address\")", "assert_kind_of IOError, error", "assert_not_nil error", "assert_includes error.message, \"form#new[done]\""].each do |line|
      assert_nil first("", handler.(line)), line
    end
    ["raise error, \"a\"", "raise Other, error", "raise Other, cause: error", "other.raise error", "raise unless error.message.include?(\"name\")", "raise unless error.message.include?(\"method 'a\")",
      "raise unless error.message.include?(\"  a b\")", "raise unless error.message.include?(text)", "raise unless error.message == \"a b\"", "error.message.include?(\"a b\") { 1 }", "assert_kind_of IOError, error, error.message",
      "assert_kind_of error, IOError", "assert_equal nil, error", "assert_includes error.message, \"name\"", "assert_includes \"a b\", error.message", "other.assert_kind_of IOError, error"].each do |line|
      assert first("", handler.(line)), line
    end
    assert first("def raise(error) = keep(error)", handler.("raise error"))
    assert first("config.mode = :raise\ndefine_method(:raise) { |error| keep(error) }", handler.("raise error"))
    assert_nil first("config.mode = :raise", handler.("raise error"))
    assert first("class String\n  def include?(text) = keep(self)\nend", handler.("raise unless error.message.include?(\"a b\")"))
  end

  def test_a_list_of_errors_that_a_test_reads
    {
      "no assertion" => GATHERED.sub(/  assert_empty.*\n/, ""), "another assertion" => GATHERED.sub(/assert_empty errors.*/, "assert_equal [], errors"),
      "a read beside it" => GATHERED.sub("  assert_empty", "  puts errors\n  assert_empty"), "an assertion under a condition" => GATHERED.sub(/assert_empty errors(.*)/) { "assert_empty(errors) if $a" },
      "no test" => GATHERED.sub("test_call", "call"), "a second list" => GATHERED.sub("  assert_empty", "  errors = []\n  assert_empty"),
      "a handler after it" => "#{GATHERED.delete_suffix("end")}  begin\n    run\n  rescue => error\n    errors << error\n  end\nend", "a return" => GATHERED.sub("  Thread", "  return if $a\n  Thread"),
      "the value of the thread" => GATHERED.sub(".join\n", ".value.name\n"), "more in the handler" => GATHERED.sub("    LOCK", "    puts error\n    LOCK"),
      "another name" => GATHERED.sub("errors = []", "errors = all = []")
    }.each { |what, text| assert first("", text), what }
    assert first("def assert_empty(list, *) = keep(list)", GATHERED)
  end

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
      "a class above it" => "begin\n  run\nrescue StandardError => error\n  keep error.message\nend",
      "one class of the list" => "begin\n  run\nrescue Refused, NameError => error\n  keep error.message\nend",
      "no class" => "begin\n  run\nrescue => error\n  keep error.message\nend",
      "a module" => "begin\n  run\nrescue Passing => error\n  keep error.message\nend",
      "a class that no signature declares" => "begin\n  run\nrescue Unknown => error\n  keep error.message\nend",
      "a computed class" => "begin\n  run\nrescue pick(:Refused) => error\n  keep error.message\nend",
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
      "the message of a library that passes one on" => "begin\n  run\nrescue ActionView::Template::Error => error\n  keep error.message\nend",
      "an instance variable" => "begin\n  run\nrescue Refused => @error\nend",
      "another constant of the name" => "Refused = NoMethodError\nbegin\n  run\nrescue Refused => error\n  keep error.message\nend",
      "a constant set by name" => "Object.const_set(:Refused, NoMethodError)\nbegin\n  run\nrescue Refused => error\n  keep error.message\nend",
      "a class that says what it takes" => "class Refused\n  def self.===(other) = true\nend\nbegin\n  run\nrescue Refused => error\n  keep error.message\nend",
      "a list that can grow" => "LATE = [Refused]\nbegin\n  run\nrescue *LATE => error\n  keep error.message\nend",
      "a list that holds one" => "LATE = [Refused, NoMethodError].freeze\nbegin\n  run\nrescue *LATE => error\n  keep error.message\nend",
      "a list with two writes" => "LATE = [Refused].freeze\nmodule Shop\n  LATE = [NameError].freeze\nend\nbegin\n  run\nrescue *LATE => error\n  keep error.message\nend",
      "a list set by name" => "LATE = [Refused].freeze\nShop.const_set(:LATE, [NameError])\nbegin\n  run\nrescue *LATE => error\n  keep error.message\nend",
      "a message of its own" => "class Refused\n  def message = \"\#{super} \#{$stdout.inspect}\"\nend\nbegin\n  run\nrescue Lost => error\n  keep error.message\nend",
      "a message of a class below" => "class Lost\n  def message = other\nend\nbegin\n  run\nrescue Refused => error\n  keep error.message\nend",
      "a message from a module" => "class Refused\n  include Passing\nend\nbegin\n  run\nrescue Lost => error\n  keep error.message\nend",
      "a computed definition" => "class Refused\n  NAMES.each { |name| define_method(name) { 1 } }\nend\nbegin\n  run\nrescue Refused => error\n  keep error.message\nend",
      "a reader that a macro of the project makes" => "module Passing\n  def marked(name) = class_eval(\"def \#{name} = other\")\nend\nclass Refused\n  extend Passing\n  marked :code\nend\nbegin\n  run\nrescue Refused => error\n  #{use}\nend",
      "a definition through a send" => "Refused.send(:define_method, \"mess\" + \"age\") { other }\nbegin\n  run\nrescue Refused => error\n  keep error.message\nend",
      "a definition in code made at run time" => "Refused.class_eval(\"def mess\" + \"age = other\")\nbegin\n  run\nrescue Refused => error\n  keep error.message\nend",
      "an alias in parts" => "PART = \"mess\"\nclass Refused\n  alias :\"\#{PART}age\" other\nend\nbegin\n  run\nrescue Refused => error\n  keep error.message\nend",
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
      "a local of a class above" => "def test_call\n  error = assert_raises(NameError) { run }\n  keep error.message\nend",
      "no class" => "def test_call\n  error = assert_raises { run }\n  keep error.message\nend",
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

  # Code outside the tests sends names that no text shows. It may run a test
  # only with an object of the test's class in hand, which a rename assumes
  # and says.
  def test_a_send_of_any_name_outside_the_tests_is_an_assumption
    dropped = "class CallTest\n  def test_call\n    assert_raises(NameError) { run }\n  end\nend"
    sender = "#{CLASSES}\n#{SENDER}"
    line = sender.lines.index { _1.include?("send") } + 1
    readers(sender, dropped) do |found|
      assert_nil found.first("text.rb")
      assert_equal "classes.rb:#{line}", found.assumed
    end
    readers(CLASSES, dropped) do |found|
      assert_nil found.first("text.rb")
      assert_nil found.assumed
    end
    readers(sender, "run") do |found|
      assert_nil found.first("text.rb")
      assert_nil found.assumed
    end
  end

  # The whole way: the line is in the output, and --strict refuses.
  def test_the_assumption_about_sends_is_said_once
    copy("nil_union")
    FileUtils.mkdir_p(File.join(@copy, "test"))
    File.write(File.join(@copy, "test/shelf_test.rb"), "class ShelfTest\n  def test_show\n    assert_raises(NoMethodError) { Window.new.show(nil) }\n  end\nend\n")
    File.write(File.join(@copy, "pick.rb"), "def pick(one, name) = one.public_send(name)\n")
    status, rows, = tydy("rename", "Owner#label", "title", fixture: "nil_union")
    assert_equal 0, status, rows.inspect
    said = kind(rows, "assumption").select { _1["reason"].start_with?("a send of a name that the text does not show") }
    assert_equal [["pick.rb", 1]], said.map { [_1["path"], _1["line"]] }
    status, rows, = tydy("rename", "Owner#label", "title", "--strict", fixture: "nil_union")
    assert_equal 1, status
    assert_includes kind(rows, "blocker").map { _1["path"] }, "pick.rb"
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
    joined = ["CallTest.new.send(\"te\" \"st_call\").name", "CallTest.class_eval 'define_method(\"te\" \"st_call\") { super().name }'", "CallTest.new.send(\"te\" \"st_#{"\#{kind}"}\").name"]
    ["CallTest.new.test_call.name", "class CallTest\n  def again = test_call.name\nend", "class CallTest\n  alias again test_call\nend", "CallTest.new.send(:\"test_#{"\#{kind}"}\").name", *joined].each do |text|
      assert_match(/\Atext\.rb:\d+\z/, first(CLASSES, "#{test}\n#{text}").to_s, text)
    end
  end

  # A second body of the name has the first one behind its `super`.
  def test_a_test_method_that_another_one_overrides
    written = "def test_call\n    assert_raises(NameError) { run }\n  end"
    made = "test \"call\" do\n    assert_raises(NameError) { run }\n  end"
    {
      "a class below" => ["class CallTest\n  #{written}\nend", "class AgainTest < CallTest\n  def test_call = puts(super.name)\nend"],
      "a class that includes the test" => ["module Calls\n  #{written}\nend", "class CallTest\n  include Calls\n  def test_call = puts(super.name)\nend"],
      "a module ahead of the test" => ["class CallTest\n  prepend Calls\n  #{written}\nend", "module Calls\n  def test_call = puts(super.name)\nend"],
      "a def over a made test" => ["class CallTest\n  #{made}\nend", "class AgainTest < CallTest\n  def test_call = puts(super.name)\nend"],
      "a made test over a def" => ["class CallTest\n  #{written}\nend", "class AgainTest < CallTest\n  test(\"call\") { puts super().name }\nend"],
      "a made test over another" => ["class CallTest\n  #{made}\nend", "class AgainTest < CallTest\n  test(\"call\") { puts super().name }\nend"],
      "a made test of any name" => ["class CallTest\n  #{made}\nend", "class AgainTest < CallTest\n  test(\"#{"\#{verb}"}\") { puts super().name }\nend"]
    }.each do |label, (test, again)|
      assert_nil first(CLASSES, test), label
      assert_nil first(CLASSES, "#{test}\n#{again.sub(/test_call|"call"|"\#\{verb\}"/) { _1.start_with?("\"") ? "\"other\"" : "test_other" }}"), label
      assert_match(/\Atext\.rb:\d+\z/, first(CLASSES, "#{test}\n#{again}").to_s, label)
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

  # What a block gives goes nowhere where the method around it only yields
  # and drops what it got, or gives it back to a call that nobody reads.
  def test_an_assertion_that_ends_a_block
    inner = "assert_raises(NameError) { run }"
    test = ->(body, more = "") { "class CallTest\n  def test_call\n    #{body}\n  end\n#{more}end" }
    helper = ->(body) { "  def with_shop(name = 1)\n    #{body}\n  end\n" }
    {
      "an assertion of Active Support" => test.("assert_no_difference(-> { 1 }) { #{inner} }"), "a file" => test.("File.open(path) { #{inner} }"),
      "an ensure" => test.("#{inner}\n  ensure\n    run"),
      "a helper" => test.("with_shop { #{inner} }", helper.("yield 1\n    nil")), "a helper that gives it back" => test.("with_shop { #{inner} }", helper.("run\n    yield\n  ensure\n    run")),
      "a helper in another block" => test.("with_shop { #{inner} }", helper.("Tempfile.create(name) { |file| yield file }"))
    }.each { |what, text| assert_nil first(CLASSES, text), what }
    {
      "a helper that reads it" => helper.("puts yield.name"), "one that keeps it" => helper.("@kept = yield"), "one with a block it names" => "  def with_shop(&block) = keep(block)\n",
      "one that yields in an unknown block" => helper.("other { yield }"), "one that gives it to super" => helper.("super"), "one that evaluates" => helper.("binding.eval(\"yield.name\")"),
      "a second body" => helper.("yield") + helper.("yield.name"), "one of another name" => "  def with_shops = yield\n"
    }.each { |what, more| assert_match(/\Atext\.rb:\d+\z/, first(CLASSES, test.("with_shop { #{inner} }", more)).to_s, what) }
    {
      "the value of the wrapper" => test.("puts assert_no_difference(-> { 1 }) { #{inner} }.name"), "the value of the helper" => test.("puts with_shop { #{inner} }.name", helper.("yield")),
      "a wrapper of its own" => "#{test.("assert_no_difference(-> { 1 }) { #{inner} }")}\ndef assert_no_difference(*) = yield.name",
      "another open" => test.("Shelf.open(path) { #{inner} }"), "an open of a class of its own" => "module Shop\n  class File\n    def self.open(*) = yield.name\n  end\n  #{test.("File.open(path) { #{inner} }")}\nend", "an open of its own" => "#{test.("File.open(path) { #{inner} }")}\nclass File\n  def self.open(*) = yield.name\nend",
      "a class below" => "#{test.("with_shop { #{inner} }", helper.("yield"))}\nclass LowTest < CallTest\n  def with_shop = keep(yield)\nend"
    }.each { |what, text| assert_match(/\Atext\.rb:\d+\z/, first(CLASSES, text).to_s, what) }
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

  def first(*texts) = readers(*texts) { _1.first("text.rb") }

  def readers(*texts)
    Dir.mktmpdir("tydy") do |dir|
      File.write(File.join(dir, "classes.rb"), texts.fetch(0))
      File.write(File.join(dir, "text.rb"), texts.fetch(1))
      assert Prism.parse(texts.fetch(1)).success?, texts.fetch(1)
      yield Tydy::ExceptionReaders.new(Tydy::Source.new(dir, %w[classes.rb text.rb]), hierarchy, nil)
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
