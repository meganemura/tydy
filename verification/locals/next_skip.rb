# frozen_string_literal: true

# next leaves the rest of one block iteration unrun. extract-local
# of key() after next writes the assignment still after next, so a
# skipped iteration still records nothing. inline-local refuses
# saved = key() when next sits between the assignment and the read.
# It writes item.fetch(:tea) when the symbol is the next statement
# and next cannot skip it. The premises are Rbs.NextSkip in rbs-lean.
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
    def many: (Array[Hash[Symbol, String]?]) -> Array[String]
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

AFTER = program(<<~RUBY.chomp, '"cup"')
  items.map do |item|
    next "" if item.nil?
    item.fetch(key())
  end
RUBY

BEFORE = program(<<~RUBY.chomp, '"cup"')
  items.map do |item|
    saved = key()
    next "" if item.nil?
    item.fetch(saved)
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
  Dir.mktmpdir("next-skip") do |dir|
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

hash = { tea: "cup" }
abort "skipped iteration ran key" unless observe(AFTER, :many, [nil]) == { "value" => [""], "events" => [] }
abort "completed iteration skipped key" unless observe(AFTER, :many, [hash]) == { "value" => ["cup"], "events" => [:key] }
abort "hoist dropped the skipped event" unless observe(BEFORE, :many, [nil]) == { "value" => [""], "events" => [:key] }
abort "hoist changed the completed iteration" unless observe(BEFORE, :many, [hash]) == { "value" => ["cup"], "events" => [:key] }
abort "pure read changed" unless observe(PURE, :once, hash) == { "value" => "cup", "events" => [] } &&
  observe(PURE_WRITTEN, :once, hash) == { "value" => "cup", "events" => [] }

status, rows, actual, actual_sig = edit(AFTER, "extract-local", "key()", "key()")
result = rows.last.fetch("result")
abort rows.inspect unless status.zero? && result.values_at("verdict", "proof") == %w[written checked] &&
  actual.include?("next \"\" if item.nil?") && actual.include?("saved = key()") &&
  actual.include?("item.fetch(saved)") && actual_sig == SIGNATURE
abort "extract moved key before next: #{actual}" unless actual.index("next") < actual.index("saved = key()")
abort "extract ran the skipped effect" unless observe(actual, :many, [nil]) == { "value" => [""], "events" => [] }
abort "extract dropped the completed effect" unless observe(actual, :many, [hash]) == { "value" => ["cup"], "events" => [:key] }

status, rows, actual, actual_sig = edit(BEFORE, "inline-local", "saved = key()")
result = rows.last.fetch("result")
reason = rows.filter_map { _1.dig("blocker", "reason") }
abort rows.inspect unless status == 1 && result["verdict"] == "refused" &&
  reason == ["the value runs code, and other code runs between the assignment and the read"] &&
  actual == BEFORE && actual_sig == SIGNATURE

status, rows, actual, actual_sig = edit(PURE, "inline-local", "saved = :tea")
result = rows.last.fetch("result")
abort rows.inspect unless status.zero? && result.values_at("verdict", "proof") == %w[written checked] &&
  actual.include?("item.fetch(:tea)") && !actual.include?("saved") && actual.include?('["cup"]') &&
  actual_sig == SIGNATURE && observe(actual, :once, hash) == { "value" => "cup", "events" => [] }

puts "Next skip: extract-local left key() after next, and inline-local refused the hoist."
puts "inline-local wrote the symbol read that next cannot skip."
