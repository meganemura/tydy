# frozen_string_literal: true

# The body mismatch sits on the method name in def pick.
# The call on the next method is a different span, and its
# printed return follows the comment. The role value stays :same.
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

DEFINITION = { "line" => 6, "start" => 6, "end" => 10 }.freeze
CALL = { "line" => 11, "start" => 4, "end" => 15 }.freeze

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

def source(comment)
  <<~RUBY
    class Tray
      attr_reader :events
      def initialize
        @events = []
      end
      def pick(role)
        @events << role
        role
      end
      def value
        pick(:same) # $ #{comment}
      end
    end
  RUBY
end

def slice(text, place)
  line = text.lines.fetch(place.fetch("line") - 1)
  line.byteslice(place.fetch("start"), place.fetch("end") - place.fetch("start"))
end

def observe(text)
  shop = Module.new
  shop.module_eval(text)
  tray = shop::Tray.new
  { "value" => tray.value, "events" => tray.events.dup }
end

def scarp(text)
  Dir.mktmpdir("mismatch-range") do |dir|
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
      "method" => diag.dig("context", "method_name"),
      "diagnostic" => {
        "line" => diag.dig("start", "line"),
        "start" => diag.dig("start", "column"),
        "end" => diag.dig("end", "column")
      },
      "return" => call.fetch("return_type"),
      "call" => {
        "line" => call.dig("start", "line"),
        "start" => call.dig("start", "column"),
        "end" => call.dig("end", "column")
      }
    }
  end
end

%w[String Symbol].each do |comment|
  text = source(comment)
  abort observe(text).inspect unless observe(text) == { "value" => :same, "events" => [:same] }
  abort slice(text, DEFINITION).inspect unless slice(text, DEFINITION) == "pick"
  abort slice(text, CALL).inspect unless slice(text, CALL) == "pick(:same)"
  report = scarp(text)
  abort report.inspect unless report.fetch("code") == "Ruby::MethodBodyTypeMismatch" &&
    report.fetch("method") == "pick" &&
    report.fetch("diagnostic") == DEFINITION &&
    report.fetch("call") == CALL &&
    report.fetch("return") == "::#{comment}"
end

puts "Mismatch range: both comments mark def pick, not the call."
puts "String still prints ::String, and the role stays :same."
