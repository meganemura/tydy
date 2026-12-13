# frozen_string_literal: true

# Two pick(:same) calls are different sites. The selector's place
# distinguishes them. extract-local of the call that carries String
# keeps that comment on the moved call and Symbol on the other.
# Exchanging the comments keeps the Ruby result. The premises are
# Rbs.TypeArgumentPlace in rbs-lean.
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
  Dir.mktmpdir("pick-places") do |dir|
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
  Dir.mktmpdir("pick-places-scarp") do |dir|
    FileUtils.mkdir_p(File.join(dir, "sig"))
    File.write(File.join(dir, "sig/tray.rbs"), SIGNATURE)
    File.write(File.join(dir, "probe.rb"), text)
    File.write(File.join(dir, "Steepfile"), "target :app do\n  signature \"sig\"\n  check \"probe.rb\"\nend\n")
    out, err, status = Open3.capture3(scarp_command, "check", "--format=json", "--calls", "--jobs=1", chdir: dir)
    abort err unless status.success? && out.start_with?("{")
    file = JSON.parse(out).fetch("files").find { _1["path"] == "probe.rb" }
    diags = file.fetch("diagnostics").map { _1.fetch("code") }
    calls = file.fetch("calls").select { _1["method_name"] == "pick" }
    [diags, calls.map { |call| [call["method_decls"], call["return_type"], (call["arguments"] || []).map { _1["type"] }] }]
  end
end

swapped = SOURCE.sub("# $ String", "# $ Temporary").sub("# $ Symbol", "# $ String").sub("# $ Temporary", "# $ Symbol")
expected = { "value" => :same, "events" => [:same, :used, :same] }
[SOURCE, EXTRACTED, swapped].each do |text|
  abort observe(text).inspect unless observe(text) == expected
  diags, calls = scarp(text)
  abort diags.inspect unless diags.empty? && calls.size == 2 && calls.all? { |decls, ret, args|
    decls == ["::Tray#pick"] && ret == "::Symbol" && args == ["::Symbol"]
  }
end

line = SOURCE.lines.index { _1.include?("pick(:same) # $ String") } + 1
status, rows, extracted = edit(SOURCE, ["extract-local", "lib/tray.rb:#{line}", "pick(:same)", "saved"])
result = rows.last.fetch("result")
abort rows.inspect unless status.zero? && result.values_at("verdict", "proof") == %w[written checked] &&
  extracted == EXTRACTED
abort "extract merged the selectors" unless extracted.scan("pick(:same)").size == 2 &&
  extracted.include?("pick(:same) # $ String") && extracted.include?("pick(:same) # $ Symbol")

puts "Selector place: extract kept both pick(:same) calls and their comments."
puts "Exchanging the comments keeps the Ruby result."
