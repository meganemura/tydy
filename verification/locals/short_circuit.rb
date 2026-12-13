# frozen_string_literal: true

# extract-local must not run the right operand of && or || on the
# path that skips it. key() is such an operand: the forced move keeps
# the short-circuit result and records :key. A symbol in item.fetch(:tea)
# always runs, so that call can be named first. The same symbol under
# && or || is refused. The premises are Rbs.ShortCircuit in rbs-lean.
require "json"
require "stringio"
require "tmpdir"
require "fileutils"
require_relative "../../lib/tydy"

OPERATOR = <<~RBS.freeze
  class Tray
    @events: Array[Symbol]
    attr_reader events: Array[Symbol]
    def initialize: () -> void
    def key: () -> Symbol
    def value: (bool flag, Hash[Symbol, String] item) -> (bool | String)
  end
RBS

PLAIN = <<~RBS.freeze
  class Tray
    @events: Array[Symbol]
    attr_reader events: Array[Symbol]
    def initialize: () -> void
    def key: () -> Symbol
    def value: (Hash[Symbol, String] item) -> String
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

def program(params, body)
  <<~RUBY
    class Tray
      attr_reader :events
      def initialize
        @events = []
      end

      def key
        @events << :key
        :tea
      end

      def value(#{params})
        #{body}
      end
    end
  RUBY
end

def observe(text, arguments)
  shop = Module.new
  shop.module_eval(text)
  tray = shop::Tray.new
  value = tray.value(*arguments)
  { "value" => value, "events" => tray.events.dup }
end

def extract(text, signature, expression)
  Dir.mktmpdir("short-circuit") do |dir|
    FileUtils.mkdir_p(File.join(dir, "lib"))
    FileUtils.mkdir_p(File.join(dir, "sig"))
    ruby = File.join(dir, "lib/tray.rb")
    rbs = File.join(dir, "sig/tray.rbs")
    File.write(ruby, text)
    File.write(rbs, signature)
    File.write(File.join(dir, "Steepfile"), PROJECT)
    line = text.lines.index { _1.include?("fetch") }
    abort "missing fetch" unless line
    out = StringIO.new
    err = StringIO.new
    status = Tydy::CLI.new(out, err).run(
      ["extract-local", "lib/tray.rb:#{line + 1}", expression, "saved", "--write", "--root", dir, "--checker", scarp_command]
    )
    abort err.string unless err.string.empty?
    rows = out.string.lines.map { JSON.parse(_1) }
    [status, rows, File.read(ruby), File.read(rbs)]
  end
end

item = { tea: "cup" }
and_key = program("flag, item", "flag && item.fetch(key())")
or_key = program("flag, item", "flag || item.fetch(key())")
and_sym = program("flag, item", "flag && item.fetch(:tea)")
or_sym = program("flag, item", "flag || item.fetch(:tea)")
plain = program("item", "item.fetch(:tea)")
written = plain.sub("    item.fetch(:tea)", "    saved = :tea\n    item.fetch(saved)")
and_forced = and_key.sub("    flag && item.fetch(key())", "    saved = key()\n    flag && item.fetch(saved)")
or_forced = or_key.sub("    flag || item.fetch(key())", "    saved = key()\n    flag || item.fetch(saved)")

abort "false && ran key" unless observe(and_key, [false, item]) == { "value" => false, "events" => [] }
abort "forced && dropped :key" unless observe(and_forced, [false, item]) == { "value" => false, "events" => [:key] }
abort "true && changed" unless observe(and_key, [true, item]) == { "value" => "cup", "events" => [:key] } &&
  observe(and_forced, [true, item]) == { "value" => "cup", "events" => [:key] }
abort "true || ran key" unless observe(or_key, [true, item]) == { "value" => true, "events" => [] }
abort "forced || dropped :key" unless observe(or_forced, [true, item]) == { "value" => true, "events" => [:key] }
abort "false || changed" unless observe(or_key, [false, item]) == { "value" => "cup", "events" => [:key] } &&
  observe(or_forced, [false, item]) == { "value" => "cup", "events" => [:key] }
abort "plain changed" unless observe(plain, [item]) == { "value" => "cup", "events" => [] } &&
  observe(written, [item]) == { "value" => "cup", "events" => [] }

reason = "other code runs before the expression in its statement, or may skip or repeat it"
[[and_key, OPERATOR, "key()"], [or_key, OPERATOR, "key()"], [and_sym, OPERATOR, ":tea"], [or_sym, OPERATOR, ":tea"]].each do |text, signature, expression|
  status, rows, actual, actual_sig = extract(text, signature, expression)
  result = rows.last.fetch("result")
  reasons = rows.filter_map { _1.dig("blocker", "reason") }
  abort rows.inspect unless status == 1 && result["verdict"] == "refused" && result["edits"].zero? &&
    reasons == [reason] && actual == text && actual_sig == signature
end

status, rows, actual, actual_sig = extract(plain, PLAIN, ":tea")
result = rows.last.fetch("result")
abort rows.inspect unless status.zero? && result.values_at("verdict", "proof") == %w[written checked] &&
  actual == written && actual_sig == PLAIN

puts "Short circuit: extract-local refused key() and :tea under && and ||, and wrote the plain fetch."
puts "The forced effectful hoist keeps the short-circuit result and records :key."
