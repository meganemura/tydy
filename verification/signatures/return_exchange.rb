# frozen_string_literal: true

# [T] (Symbol) -> T prints the comment as the return. Exchanging
# the two comments exchanges those returns. extract-local and
# inline-local keep each comment with its return. CRuby still
# returns :same. The premises are ReturnExchange in verification/lean.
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
    def raw: (Symbol) -> untyped
    def pick: [T] (Symbol) -> T
    def use: (untyped) -> untyped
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
    attr_reader :events
    def initialize
      @events = []
    end
    def raw(role)
      @events << role
      role
    end
    def pick(role)
      raw(role)
    end
    def use(value)
      @events << :used
      value
    end
    def value
      use(
        pick(:same) # $ String
      )
      pick(:same) # $ Symbol
    end
  end
RUBY

EXTRACTED = <<~RUBY
  class Tray
    attr_reader :events
    def initialize
      @events = []
    end
    def raw(role)
      @events << role
      role
    end
    def pick(role)
      raw(role)
    end
    def use(value)
      @events << :used
      value
    end
    def value
      saved = pick(:same) # $ String
      use(
        saved
      )
      pick(:same) # $ Symbol
    end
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

def edit(text, args)
  Dir.mktmpdir("return-exchange") do |dir|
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

def comments(text)
  text.lines.filter_map do |line|
    match = line.match(/#\s*\$\s*(\S+)/)
    match[1] if match
  end
end

def observe(text)
  shop = Module.new
  shop.module_eval(text)
  tray = shop::Tray.new
  { "value" => tray.value, "events" => tray.events.dup }
end

def scarp(text)
  Dir.mktmpdir("return-exchange-scarp") do |dir|
    FileUtils.mkdir_p(File.join(dir, "sig"))
    File.write(File.join(dir, "sig/tray.rbs"), SIGNATURE)
    File.write(File.join(dir, "probe.rb"), text)
    File.write(File.join(dir, "Steepfile"), "target :app do\n  signature \"sig\"\n  check \"probe.rb\"\nend\n")
    out, err, status = Open3.capture3(scarp_command, "check", "--format=json", "--calls", "--jobs=1", chdir: dir)
    abort err unless status.success? && out.start_with?("{")
    file = JSON.parse(out).fetch("files").find { _1["path"] == "probe.rb" }
    diags = file.fetch("diagnostics").map { _1.fetch("code") }
    calls = file.fetch("calls").select { _1["method_name"] == "pick" }.map do |call|
      [call.fetch("return_type"), (call["arguments"] || []).map { _1["type"] }]
    end
    [diags, calls]
  end
end

swapped = SOURCE.sub("# $ String", "# $ Temporary").sub("# $ Symbol", "# $ String").sub("# $ Temporary", "# $ Symbol")
expected = { "value" => :same, "events" => [:same, :used, :same] }
printed = {
  SOURCE => [["::String", ["::Symbol"]], ["::Symbol", ["::Symbol"]]],
  EXTRACTED => [["::String", ["::Symbol"]], ["::Symbol", ["::Symbol"]]],
  swapped => [["::Symbol", ["::Symbol"]], ["::String", ["::Symbol"]]]
}
notes = { SOURCE => %w[String Symbol], EXTRACTED => %w[String Symbol], swapped => %w[Symbol String] }
printed.each_key do |text|
  abort comments(text).inspect unless comments(text) == notes.fetch(text)
  abort observe(text).inspect unless observe(text) == expected
  diags, calls = scarp(text)
  abort [diags, calls].inspect unless diags.empty? && calls == printed.fetch(text)
end
abort "exchange kept the printed returns" if printed.fetch(SOURCE) == printed.fetch(swapped)

line = SOURCE.lines.index { _1.include?("pick(:same) # $ String") } + 1
status, rows, extracted = edit(SOURCE, ["extract-local", "lib/tray.rb:#{line}", "pick(:same)", "saved"])
result = rows.last.fetch("result")
abort rows.inspect unless status.zero? && result.values_at("verdict", "proof") == %w[written checked] &&
  extracted == EXTRACTED

local = extracted.lines.index { _1.include?("saved = pick(:same)") } + 1
status, rows, restored = edit(extracted, ["inline-local", "lib/tray.rb:#{local}"])
result = rows.last.fetch("result")
abort rows.inspect unless status.zero? && result.values_at("verdict", "proof") == %w[written checked] &&
  restored == SOURCE

puts "Return exchange: String prints ::String and Symbol prints ::Symbol."
puts "Exchanging the comments exchanges those returns. The role stays :same."
