# frozen_string_literal: true

# The comment on pick(:same) says String. Scarp's return type is
# ::Symbol. The Ruby value stays :same. The premises are
# Rbs.TypeArgumentComment in rbs-lean.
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
    def pick: [T] (Symbol, ?Symbol?) -> Symbol
    def use: (Symbol) -> Symbol
    def value: () -> Symbol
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
    def pick(role, value = nil)
      @events << role
      value || role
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
    def initialize
      @events = []
    end
    def events = @events
    def pick(role, value = nil)
      @events << role
      value || role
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
  Dir.mktmpdir("comment-return") do |dir|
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
  Dir.mktmpdir("comment-return-scarp") do |dir|
    FileUtils.mkdir_p(File.join(dir, "sig"))
    File.write(File.join(dir, "sig/tray.rbs"), SIGNATURE)
    File.write(File.join(dir, "probe.rb"), text)
    File.write(File.join(dir, "Steepfile"), "target :app do\n  signature \"sig\"\n  check \"probe.rb\"\nend\n")
    out, err, status = Open3.capture3(scarp_command, "check", "--format=json", "--calls", "--jobs=1", chdir: dir)
    abort err unless status.success? && out.start_with?("{")
    file = JSON.parse(out).fetch("files").find { _1["path"] == "probe.rb" }
    diags = file.fetch("diagnostics").map { _1.fetch("code") }
    returns = file.fetch("calls").select { _1["method_name"] == "pick" }.map { _1.fetch("return_type") }
    [diags, returns]
  end
end

expected = { "value" => :same, "events" => [:same, :used, :same] }
[SOURCE, EXTRACTED].each do |text|
  abort comments(text).inspect unless comments(text) == %w[String Symbol]
  abort observe(text).inspect unless observe(text) == expected
  diags, returns = scarp(text)
  abort [diags, returns].inspect unless diags.empty? && returns == ["::Symbol", "::Symbol"]
end

line = SOURCE.lines.index { _1.include?("pick(:same) # $ String") } + 1
status, rows, extracted = edit(SOURCE, ["extract-local", "lib/tray.rb:#{line}", "pick(:same)", "saved"])
result = rows.last.fetch("result")
abort rows.inspect unless status.zero? && result.values_at("verdict", "proof") == %w[written checked] &&
  extracted == EXTRACTED

puts "Comment text: String stays, and Scarp still returns ::Symbol."
puts "The Ruby result stays :same."
