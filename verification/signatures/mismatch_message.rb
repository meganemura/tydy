# frozen_string_literal: true

# The body mismatch names ::Symbol and T for both comments. It does
# not name the String call's printed return. The role value stays
# :same. The premises are Rbs.TypeArgumentMismatch in rbs-lean.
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

MESSAGE = "Cannot allow method body have type `::Symbol` because declared as type `T`\n  ::Symbol <: T"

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

def observe(text)
  shop = Module.new
  shop.module_eval(text)
  tray = shop::Tray.new
  { "value" => tray.value, "events" => tray.events.dup }
end

def scarp(text)
  Dir.mktmpdir("mismatch-message") do |dir|
    FileUtils.mkdir_p(File.join(dir, "sig"))
    File.write(File.join(dir, "sig/tray.rbs"), SIGNATURE)
    File.write(File.join(dir, "probe.rb"), text)
    File.write(File.join(dir, "Steepfile"), "target :app do\n  signature \"sig\"\n  check \"probe.rb\"\nend\n")
    out, err, status = Open3.capture3(scarp_command, "check", "--format=json", "--calls", "--jobs=1", chdir: dir)
    abort err unless [0, 1].include?(status.exitstatus) && out.start_with?("{")
    file = JSON.parse(out).fetch("files").find { _1["path"] == "probe.rb" }
    diags = file.fetch("diagnostics").map { |diag| [diag.fetch("code"), diag.fetch("message")] }
    calls = file.fetch("calls").select { _1["method_name"] == "pick" }.map { _1.fetch("return_type") }
    [diags, calls]
  end
end

%w[String Symbol].each do |comment|
  text = source(comment)
  abort observe(text).inspect unless observe(text) == { "value" => :same, "events" => [:same] }
  diags, calls = scarp(text)
  abort diags.inspect unless diags == [["Ruby::MethodBodyTypeMismatch", MESSAGE]]
  abort calls.inspect unless calls == ["::#{comment}"]
end
abort "the message names the String return" if MESSAGE.include?("::String")

puts "Mismatch message: both comments name the body ::Symbol and the declaration T."
puts "The String call still returns ::String, and the role stays :same."
