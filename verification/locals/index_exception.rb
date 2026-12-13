# frozen_string_literal: true

# extract-local must not run an operand that a preceding expression
# never reached. A receiver call that raises is such a predecessor:
# the forced move still raises RuntimeError, but offset() runs first.
# A string literal does not run code, so the same operand can move.
# The premises are Rbs.IndexException in rbs-lean: a pure predecessor
# preserves the outcome, and a failing one skips the operand.
require "json"
require "stringio"
require "tmpdir"
require "fileutils"
require_relative "../../lib/tydy"

SIGNATURE = <<~RBS.freeze
  class Tray
    @events: Array[Symbol]
    attr_reader events: Array[Symbol]
    def initialize: () -> void
    def receiver: () -> String
    def offset: () -> Range[Integer]
    def value: () -> String?
  end
RBS

# scarp reads the project from a file named Steepfile.
PROJECT = <<~RUBY.freeze
  target :lib do
    signature "sig"
    check "lib"
  end
RUBY

def scarp_command
  path = ENV["SCARP"]
  return path if path && File.executable?(path)
  begin
    require "scarp"
    return Scarp.executable if File.executable?(Scarp.executable)
  rescue LoadError
  end
  abort "set SCARP to the scarp binary"
end

# The two receivers share every other line. The forced edit is not
# a command output: it is the refused move written by hand.
def program(receiver)
  <<~RUBY
    class Tray
      attr_reader :events
      def initialize
        @events = []
      end

      def receiver
        @events << :receiver
        raise RuntimeError, "missing receiver"
      end

      def offset
        @events << :offset
        0...1
      end

      def value
        #{receiver}[offset()]
      end
    end
  RUBY
end

def observe(text)
  shop = Module.new
  shop.module_eval(text)
  tray = shop::Tray.new
  begin
    { "status" => "ok", "value" => tray.value, "events" => tray.events.dup }
  rescue StandardError => error
    { "status" => "raised", "error" => error.class.name, "message" => error.message, "events" => tray.events.dup }
  end
end

def extract(text)
  Dir.mktmpdir("index-exception") do |dir|
    FileUtils.mkdir_p(File.join(dir, "lib"))
    FileUtils.mkdir_p(File.join(dir, "sig"))
    ruby = File.join(dir, "lib/tray.rb")
    rbs = File.join(dir, "sig/tray.rbs")
    File.write(ruby, text)
    File.write(rbs, SIGNATURE)
    File.write(File.join(dir, "Steepfile"), PROJECT)
    line = text.lines.index { _1.include?("[offset()]") }
    abort "missing indexing expression" unless line
    out = StringIO.new
    err = StringIO.new
    status = Tydy::CLI.new(out, err).run(
      ["extract-local", "lib/tray.rb:#{line + 1}", "offset()", "saved", "--write", "--root", dir, "--checker", scarp_command]
    )
    abort err.string unless err.string.empty?
    rows = out.string.lines.map { JSON.parse(_1) }
    [status, rows, File.read(ruby), File.read(rbs)]
  end
end

failing = program("receiver()")
literal = program('"tea"')
forced = failing.sub("    receiver()[offset()]", "    saved = offset()\n    receiver()[saved]")
written = literal.sub('    "tea"[offset()]', "    saved = offset()\n    \"tea\"[saved]")

original_failure = { "status" => "raised", "error" => "RuntimeError", "message" => "missing receiver", "events" => [:receiver] }
forced_failure = { "status" => "raised", "error" => "RuntimeError", "message" => "missing receiver", "events" => [:offset, :receiver] }
literal_result = { "status" => "ok", "value" => "t", "events" => [:offset] }

abort "original and forced observations agree" unless observe(failing) == original_failure && observe(forced) == forced_failure
abort "literal extraction changed the result" unless observe(literal) == literal_result && observe(written) == literal_result

status, rows, actual, actual_sig = extract(failing)
result = rows.last.fetch("result")
reason = rows.filter_map { _1["blocker"] }.map { _1["reason"] }
abort rows.inspect unless status == 1 && result["verdict"] == "refused" && result["edits"].zero? &&
  reason == ["other code runs before the expression in its statement, or may skip or repeat it"] &&
  actual == failing && actual_sig == SIGNATURE

status, rows, actual, actual_sig = extract(literal)
result = rows.last.fetch("result")
abort rows.inspect unless status.zero? && result.values_at("verdict", "proof") == %w[written checked] &&
  actual == written && actual_sig == SIGNATURE

puts "Index exception: extract-local refused the failing receiver and wrote the literal control."
puts "The forced edit keeps RuntimeError and runs offset() first."
