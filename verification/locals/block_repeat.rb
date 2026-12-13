# frozen_string_literal: true

# A block can run its body once per element. inline-local refuses to
# copy key() into map, because that would repeat the call. It writes
# item.fetch(:tea) when the symbol is read once outside a block.
# extract-local of key() on its own line inside the block leaves the
# call there, so two elements still record two events. The premises
# are Rbs.BlockRepeat in rbs-lean.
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
    def key: () -> Symbol
    def many: (Array[Hash[Symbol, String]]) -> Array[String]
    def once: (Hash[Symbol, String]) -> String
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

def program(many, once)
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

      def many(items)
        #{many}
      end

      def once(item)
        #{once}
      end
    end
  RUBY
end

OUTSIDE = program(<<~RUBY.chomp, "item.fetch(:tea)")
  saved = key()
  items.map do |item|
    item.fetch(saved)
  end
RUBY

INSIDE = program(<<~RUBY.chomp, "item.fetch(:tea)")
  items.map do |item|
    item.fetch(key())
  end
RUBY

PURE = program('["cup"]', <<~RUBY.chomp)
  saved = :tea
  item.fetch(saved)
RUBY

PURE_WRITTEN = program('["cup"]', "item.fetch(:tea)")

def observe(text, method, argument)
  shop = Module.new
  shop.module_eval(text)
  tray = shop::Tray.new
  value = tray.public_send(method, argument)
  { "value" => value, "events" => tray.events.dup }
end

def edit(text, command, line_needle, expression = nil)
  Dir.mktmpdir("block-repeat") do |dir|
    FileUtils.mkdir_p(File.join(dir, "lib"))
    FileUtils.mkdir_p(File.join(dir, "sig"))
    ruby = File.join(dir, "lib/tray.rb")
    rbs = File.join(dir, "sig/tray.rbs")
    File.write(ruby, text)
    File.write(rbs, SIGNATURE)
    File.write(File.join(dir, "Steepfile"), PROJECT)
    line = text.lines.index { _1.include?(line_needle) } + 1
    args = [command, "lib/tray.rb:#{line}"]
    args << expression << "saved" if expression
    out = StringIO.new
    err = StringIO.new
    status = Tydy::CLI.new(out, err).run([*args, "--write", "--root", dir, "--checker", scarp_command])
    abort err.string unless err.string.empty?
    rows = out.string.lines.map { JSON.parse(_1) }
    [status, rows, File.read(ruby), File.read(rbs)]
  end
end

def cups(count)
  Array.new(count) { { tea: "cup" } }
end

abort "one element diverged" unless observe(OUTSIDE, :many, cups(1)) == { "value" => ["cup"], "events" => [:key] } &&
  observe(INSIDE, :many, cups(1)) == { "value" => ["cup"], "events" => [:key] }
abort "two elements did not repeat" unless observe(INSIDE, :many, cups(2)) == { "value" => ["cup", "cup"], "events" => [:key, :key] }
abort "two elements were repeated outside" unless observe(OUTSIDE, :many, cups(2)) == { "value" => ["cup", "cup"], "events" => [:key] }
abort "pure read changed" unless observe(PURE, :once, { tea: "cup" }) == { "value" => "cup", "events" => [] } &&
  observe(PURE_WRITTEN, :once, { tea: "cup" }) == { "value" => "cup", "events" => [] }

status, rows, actual, actual_sig = edit(OUTSIDE, "inline-local", "saved = key()")
result = rows.last.fetch("result")
reason = rows.filter_map { _1.dig("blocker", "reason") }
abort rows.inspect unless status == 1 && result["verdict"] == "refused" &&
  reason == ["the value runs code, and other code runs between the assignment and the read"] &&
  actual == OUTSIDE && actual_sig == SIGNATURE

status, rows, actual, actual_sig = edit(PURE, "inline-local", "saved = :tea")
result = rows.last.fetch("result")
abort rows.inspect unless status.zero? && result.values_at("verdict", "proof") == %w[written checked] &&
  actual.include?("item.fetch(:tea)") && !actual.include?("saved") && actual.include?('["cup"]') &&
  actual_sig == SIGNATURE && observe(actual, :once, { tea: "cup" }) == { "value" => "cup", "events" => [] }

status, rows, actual, actual_sig = edit(INSIDE, "extract-local", "key()", "key()")
result = rows.last.fetch("result")
abort rows.inspect unless status.zero? && result.values_at("verdict", "proof") == %w[written checked] &&
  actual.include?("saved = key()") && actual.include?("item.fetch(saved)") && actual_sig == SIGNATURE
abort "extract left the block: #{actual}" unless observe(actual, :many, cups(2)) == { "value" => ["cup", "cup"], "events" => [:key, :key] }

puts "Block repeat: inline-local refused key() and wrote the single symbol read."
puts "extract-local left key() inside the block, so two elements still record two events."
