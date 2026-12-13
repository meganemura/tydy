# frozen_string_literal: true

# extract-local of pick() inside use keeps both calls, and the
# explicit type comment stays on the call it was written on.
# inline-local restores the original bytes. A one-line use(pick())
# attaches the comment to use and omits pick. The premises are
# Rbs.TypeArgumentInventory in rbs-lean.
require "json"
require "open3"
require "stringio"
require "tmpdir"
require "fileutils"
require_relative "../../lib/tydy"

SIGNATURE = <<~RBS.freeze
  class Tray
    @events: Array[Symbol]
    def initialize: () -> void
    def events: () -> Array[Symbol]
    def pick: [T] () -> Symbol
    def use: [T] (untyped) -> untyped
    def value: () -> untyped
  end
RBS

PROJECT = <<~RUBY.freeze
  target :lib do
    signature "sig"
    check "lib"
  end
RUBY

SOURCE = <<~RUBY
  class Tray
    def initialize
      @events = []
    end
    def events = @events
    def pick
      @events << :pick
      :tea
    end
    def use(value)
      @events << :use
      value
    end
    def value
      use( # $ Symbol
        pick() # $ String
      )
    end
  end
RUBY

EXTRACTED = <<~RUBY
  class Tray
    def initialize
      @events = []
    end
    def events = @events
    def pick
      @events << :pick
      :tea
    end
    def use(value)
      @events << :use
      value
    end
    def value
      saved = pick() # $ String
      use( # $ Symbol
        saved
      )
    end
  end
RUBY

COLLAPSED = SOURCE.sub("use( # $ Symbol\n      pick() # $ String\n    )", "use(pick()) # $ String")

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

def edit(text, args)
  Dir.mktmpdir("call-site-inventory") do |dir|
    FileUtils.mkdir_p(File.join(dir, "lib"))
    FileUtils.mkdir_p(File.join(dir, "sig"))
    ruby = File.join(dir, "lib/tray.rb")
    File.write(ruby, text)
    File.write(File.join(dir, "sig/tray.rbs"), SIGNATURE)
    File.write(File.join(dir, "Steepfile"), PROJECT)
    out = StringIO.new
    err = StringIO.new
    status = Tydy::CLI.new(out, err).run([*args, "--write", "--root", dir, "--checker", scarp_command])
    abort err.string unless err.string.empty?
    rows = out.string.lines.map { JSON.parse(_1) }
    [status, rows, File.read(ruby)]
  end
end

def observe(text)
  shop = Module.new
  shop.module_eval(text)
  tray = shop::Tray.new
  { "value" => tray.value, "events" => tray.events.dup }
end

def scarp(text)
  Dir.mktmpdir("call-site-scarp") do |dir|
    FileUtils.mkdir_p(File.join(dir, "sig"))
    File.write(File.join(dir, "sig/tray.rbs"), SIGNATURE)
    File.write(File.join(dir, "probe.rb"), text)
    File.write(File.join(dir, "Steepfile"), "target :app do\n  signature \"sig\"\n  check \"probe.rb\"\nend\n")
    out, err, status = Open3.capture3(scarp_command, "check", "--format=json", "--calls", "--jobs=1", chdir: dir)
    abort err unless status.success? && out.start_with?("{")
    file = JSON.parse(out).fetch("files").find { _1["path"] == "probe.rb" }
    diags = file.fetch("diagnostics").map { _1.fetch("code") }
    calls = file.fetch("calls").select { %w[use pick].include?(_1["method_name"]) }
    [diags, calls.map { |call| [call["method_name"], call["method_decls"], call["return_type"]] }]
  end
end

expected = { "value" => :tea, "events" => [:pick, :use] }
[SOURCE, EXTRACTED, COLLAPSED].each do |text|
  abort observe(text).inspect unless observe(text) == expected
  diags, calls = scarp(text)
  abort diags.inspect unless diags.empty?
  pick = calls.assoc("pick")
  use = calls.assoc("use")
  abort calls.inspect unless pick == ["pick", ["::Tray#pick"], "::Symbol"] &&
    use&.first(2) == ["use", ["::Tray#use"]] && use.last == "untyped"
end

line = SOURCE.lines.index { _1.include?("pick() # $ String") } + 1
status, rows, extracted = edit(SOURCE, ["extract-local", "lib/tray.rb:#{line}", "pick()", "saved"])
result = rows.last.fetch("result")
abort rows.inspect unless status.zero? && result.values_at("verdict", "proof") == %w[written checked] &&
  extracted == EXTRACTED
abort "extract dropped a call" unless extracted.include?("pick() # $ String") && extracted.include?("use( # $ Symbol")

local = extracted.lines.index { _1.include?("saved = pick()") } + 1
status, rows, restored = edit(extracted, ["inline-local", "lib/tray.rb:#{local}"])
result = rows.last.fetch("result")
abort rows.inspect unless status.zero? && result.values_at("verdict", "proof") == %w[written checked] &&
  restored == SOURCE

abort "collapsed comment stayed on pick" unless COLLAPSED.include?("use(pick()) # $ String") &&
  !COLLAPSED.include?("pick() # $")

puts "Call inventory: extract kept both calls, and inline restored the bytes."
puts "The one-line form's comment is on use, so pick is omitted."
