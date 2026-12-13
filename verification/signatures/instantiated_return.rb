# frozen_string_literal: true

# [T] (Symbol) -> T instantiates the return from the comment.
# String prints ::String and Symbol prints ::Symbol. Both comments
# are MethodBodyTypeMismatch. The role value stays :same. The
# premises are Rbs.TypeArgumentInstantiation in rbs-lean.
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
  Dir.mktmpdir("instantiated-return") do |dir|
    FileUtils.mkdir_p(File.join(dir, "sig"))
    File.write(File.join(dir, "sig/tray.rbs"), SIGNATURE)
    File.write(File.join(dir, "probe.rb"), text)
    File.write(File.join(dir, "Steepfile"), "target :app do\n  signature \"sig\"\n  check \"probe.rb\"\nend\n")
    out, err, status = Open3.capture3(scarp_command, "check", "--format=json", "--calls", "--jobs=1", chdir: dir)
    abort err unless [0, 1].include?(status.exitstatus) && out.start_with?("{")
    file = JSON.parse(out).fetch("files").find { _1["path"] == "probe.rb" }
    diags = file.fetch("diagnostics").map { |diag| [diag.fetch("code"), diag.fetch("message")] }
    calls = file.fetch("calls").select { _1["method_name"] == "pick" }.map do |call|
      [call.fetch("return_type"), (call["arguments"] || []).map { _1["type"] }]
    end
    [diags, calls]
  end
end

%w[String Symbol].each do |comment|
  text = source(comment)
  abort observe(text).inspect unless observe(text) == { "value" => :same, "events" => [:same] }
  diags, calls = scarp(text)
  code, message = diags.fetch(0)
  abort diags.inspect unless diags.size == 1 && code == "Ruby::MethodBodyTypeMismatch" &&
    message.include?("declared as type `T`") && message.include?("`::Symbol`")
  abort calls.inspect unless calls == [["::#{comment}", ["::Symbol"]]]
end

puts "Instantiated return: String prints ::String and Symbol prints ::Symbol."
puts "Both comments report MethodBodyTypeMismatch, and the role stays :same."
