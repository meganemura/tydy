# frozen_string_literal: true

# A blank line after def pick and before the call leaves the body
# mismatch on line 6 and moves the call. The role value stays :same.
require "json"
require "open3"
require "tmpdir"
require "fileutils"

SIGNATURE = <<~RBS.freeze
  class Tray
    @events: Array[Symbol]
    def initialize: () -> void
    def events: () -> Array[Symbol]
    def pick: [T] (Symbol) -> T
    def value: () -> untyped
  end
RBS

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

def source(comment, gap)
  lines = [
    "class Tray",
    "  attr_reader :events",
    "  def initialize",
    "    @events = []",
    "  end",
    "  def pick(role)",
    "    @events << role",
    "    role",
    "  end"
  ]
  lines << "" if gap
  lines << "  def value"
  lines << "    pick(:same) # $ #{comment}"
  lines << "  end"
  lines << "end"
  lines.join("\n") + "\n"
end

def observe(text)
  shop = Module.new
  shop.module_eval(text)
  tray = shop::Tray.new
  { "value" => tray.value, "events" => tray.events.dup }
end

def scarp(text)
  Dir.mktmpdir("mismatch-gap") do |dir|
    FileUtils.mkdir_p(File.join(dir, "sig"))
    File.write(File.join(dir, "sig/tray.rbs"), SIGNATURE)
    File.write(File.join(dir, "probe.rb"), text)
    File.write(File.join(dir, "Steepfile"), "target :app do\n  signature \"sig\"\n  check \"probe.rb\"\nend\n")
    out, err, status = Open3.capture3(scarp_command, "check", "--format=json", "--calls", "--jobs=1", chdir: dir)
    abort err unless [0, 1].include?(status.exitstatus) && out.start_with?("{")
    file = JSON.parse(out).fetch("files").find { _1["path"] == "probe.rb" }
    diag = file.fetch("diagnostics").fetch(0)
    call = file.fetch("calls").find { _1["method_name"] == "pick" }
    {
      "code" => diag.fetch("code"),
      "line" => diag.dig("start", "line"),
      "start" => diag.dig("start", "column"),
      "end" => diag.dig("end", "column"),
      "return" => call.fetch("return_type"),
      "call_line" => call.dig("start", "line")
    }
  end
end

{ false => [6, 11], true => [6, 12] }.each do |gap, (line, call_line)|
  %w[String Symbol].each do |comment|
    text = source(comment, gap)
    abort observe(text).inspect unless observe(text) == { "value" => :same, "events" => [:same] }
    report = scarp(text)
    abort report.inspect unless report.fetch("code") == "Ruby::MethodBodyTypeMismatch" &&
      report.fetch("line") == line &&
      report.fetch("start") == 6 && report.fetch("end") == 10 &&
      report.fetch("call_line") == call_line &&
      report.fetch("return") == "::#{comment}"
  end
end

puts "Mismatch gap: a blank line below def pick leaves the diagnostic on line 6."
puts "The call moves from 11 to 12, and the role stays :same."
