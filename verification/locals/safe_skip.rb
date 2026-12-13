# frozen_string_literal: true

# extract-local must not run an argument that `&.` skips when the
# receiver is nil. key() is such an argument: the forced move still
# returns nil, and records :key. A symbol does not run code, so the
# same position can be named first. The premises are Rbs.SafeSkip in
# rbs-lean: a pure argument is quiet on nil, and a nil receiver skips
# an effectful one.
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
    def value: (Hash[Symbol, String]?) -> String?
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

def program(body)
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

      def value(item)
        #{body}
      end
    end
  RUBY
end

def observe(text, item)
  shop = Module.new
  shop.module_eval(text)
  tray = shop::Tray.new
  value = tray.value(item)
  { "value" => value, "events" => tray.events.dup }
end

def extract(text, expression)
  Dir.mktmpdir("safe-skip") do |dir|
    FileUtils.mkdir_p(File.join(dir, "lib"))
    FileUtils.mkdir_p(File.join(dir, "sig"))
    ruby = File.join(dir, "lib/tray.rb")
    rbs = File.join(dir, "sig/tray.rbs")
    File.write(ruby, text)
    File.write(rbs, SIGNATURE)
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

effect = program("item&.fetch(key())")
symbol = program("item&.fetch(:tea)")
forced = effect.sub("    item&.fetch(key())", "    saved = key()\n    item&.fetch(saved)")
written = symbol.sub("    item&.fetch(:tea)", "    saved = :tea\n    item&.fetch(saved)")
present = { tea: "cup" }

abort "nil effect was not skipped" unless observe(effect, nil) == { "value" => nil, "events" => [] }
abort "forced nil dropped :key" unless observe(forced, nil) == { "value" => nil, "events" => [:key] }
abort "present effect changed" unless observe(effect, present) == { "value" => "cup", "events" => [:key] } &&
  observe(forced, present) == { "value" => "cup", "events" => [:key] }
abort "symbol changed" unless [symbol, written].product([nil, present]).all? { |text, item|
  observe(text, item) == { "value" => item && "cup", "events" => [] }
}

status, rows, actual, actual_sig = extract(effect, "key()")
result = rows.last.fetch("result")
reason = rows.filter_map { _1["blocker"] }.map { _1["reason"] }
abort rows.inspect unless status == 1 && result["verdict"] == "refused" && result["edits"].zero? &&
  reason == ["&. may skip the expression when the receiver is nil"] &&
  actual == effect && actual_sig == SIGNATURE

status, rows, actual, actual_sig = extract(symbol, ":tea")
result = rows.last.fetch("result")
abort rows.inspect unless status.zero? && result.values_at("verdict", "proof") == %w[written checked] &&
  actual == written && actual_sig == SIGNATURE

puts "Safe navigation: extract-local refused key() and wrote the symbol."
puts "The forced edit keeps nil and records :key."
