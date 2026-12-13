# frozen_string_literal: true

# Observe the returned name independently of the final binding. The original
# and the mutant can end with the same local and still return different names.
require_relative "../support/direct_shop"

FIXTURE = File.expand_path("../../test/fixtures/tea", __dir__) #: String
SOURCE = File.read(File.join(FIXTURE, "lib/ticket.rb")) #: String
SIGNATURE = File.read(File.join(FIXTURE, "sig/ticket.rbs")) #: String

#: (String source) -> [String | singleton(ArgumentError), String]
def observe(source)
  shop = Module.new
  shop.module_eval(source)
  ticket = shop::Ticket.new
  final = nil
  trace = TracePoint.new(:return) do |event|
    next unless event.self.equal?(ticket) && event.method_id == :run
    final = event.binding.local_variable_get(:name)
  end
  value = begin
    trace.enable { ticket.run }
  rescue ArgumentError
    ArgumentError
  end
  [value, final]
end

#: (String action, String source, Array[untyped] before, Array[untyped] after, ?read: String, ?allow: bool) -> void
def check(action, source, before, after, read: "name", allow: false)
  call = "pair(#{read}, change.call)"
  if action == "move"
    command = %w[move Ticket#pair tea]
    mutant = source.sub("  def pair(name, tea)\n    tea.label(name)\n  end\n", "")
                   .sub("\nend", "\n\n  def pair(name)\n    label(name)\n  end\nend")
                   .sub(call, "change.call.pair(#{read})")
  else
    command = %w[reorder Ticket#pair tea,name]
    mutant = source.sub("def pair(name, tea)", "def pair(tea, name)").sub(call, "pair(change.call, #{read})")
  end
  abort "unexpected #{action} outcomes" unless observe(source) == before && observe(mutant) == after

  Dir.mktmpdir("capture") do |dir|
    FileUtils.cp_r(File.join(FIXTURE, "."), dir)
    ruby = File.join(dir, "lib/ticket.rb")
    rbs = File.join(dir, "sig/ticket.rbs")
    File.write(ruby, source)
    out = StringIO.new
    status = Tydy::CLI.new(out, $stderr).run([*command, "--write", "--root", dir, "--checker", "steep"])
    result = JSON.parse(out.string.lines.last).fetch("result")
    if allow
      abort out.string unless status.zero? && result.values_at("verdict", "proof") == %w[written checked]
      abort "unexpected rewrite" unless File.read(ruby) == mutant && File.read(rbs) != SIGNATURE
    else
      abort out.string unless status == 1 && result["verdict"] == "refused" && out.string.include?("may change what")
      abort "refusal edited files" unless File.read(ruby) == source && File.read(rbs) == SIGNATURE
    end
  end
end

%w[reorder move].each do |action|
  check(action, SOURCE, %w[tea jam], %w[jam jam])
  check(action, SOURCE.sub('name = "jam"', 'other = "jam"'), %w[tea tea], %w[tea tea], allow: true)
  literal = SOURCE.sub("pair(name, change.call)", 'pair("tea", change.call)')
  check(action, literal, %w[tea jam], %w[tea jam], read: '"tea"', allow: true)
end
# The planner cannot infer that this closure always exits exceptionally.
raises = SOURCE.sub("Tea.new", "raise ArgumentError")
check("reorder", raises, [ArgumentError, "jam"], [ArgumentError, "jam"])
puts "Refused both changed reads and one conservative exception case. Preserved four independent controls."
