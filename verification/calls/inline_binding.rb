# frozen_string_literal: true

# Separate an intervening write from a block that captures the new spelling.
require_relative "../support/direct_shop"

#: (String source) -> String
def observe(source)
  shop = Module.new
  shop.module_eval(source)
  shop::Ticket.new.run
end

# Each example starts with a returned "tea". The unsafe expansion returns
# "jam", even though both are well typed and contain the same calls.
#: (String body, String run, String call, String replacement, ?String reason, ?args: String, ?type: String) -> String
def verify(body, run, call, replacement, reason = nil, args: "a", type: "(String) -> String")
  definition = "  def pair(#{args})\n    #{body}\n  end\n"
  source = "class Ticket\n#{definition}  def run\n    #{run}\n  end\nend\n"
  signature = "class Ticket\n  def pair: #{type}\n  def run: () -> String\nend\n"
  expanded = source.sub(definition, "").sub(call, replacement)
  abort "unexpected observation" unless observe(source) == "tea" && observe(expanded) == (reason ? "jam" : "tea")
  Dir.mktmpdir("binding") do |dir|
    %w[lib sig].each { Dir.mkdir(File.join(dir, _1)) }
    FileUtils.cp(File.join(__dir__, "../../test/fixtures/shop/Steepfile"), dir)
    ruby = File.join(dir, "lib/ticket.rb")
    rbs = File.join(dir, "sig/ticket.rbs")
    File.write(ruby, source)
    File.write(rbs, signature)
    out = StringIO.new
    status = Tydy::CLI.new(out, $stderr).run(["inline", "Ticket#pair", "--write", "--root", dir, "--checker", "steep"])
    result = JSON.parse(out.string.lines.last).fetch("result")
    if reason
      abort out.string unless status == 1 && result["verdict"] == "refused" && out.string.include?(reason)
      abort "refusal wrote files" unless File.read(ruby) == source && File.read(rbs) == signature
      expanded
    else
      abort out.string unless status.zero? && result.values_at("verdict", "proof") == %w[written checked]
      actual = File.read(ruby)
      abort "unexpected edit" unless actual == expanded && !File.read(rbs).include?("def pair:")
      actual
    end
  end
end

proof = +<<~LEAN
  import ArgumentOrder
  open ArgumentOrder Receiver
  def idle : Action String String Failure := fun s => (.ok "", s)
  def safe (name binder : String) : Prop :=
    ∀ (value : String) (T : Type) (k : String → String → String → Result String Failure T),
      pair (read (fun t => t)) idle "tea" k =
      swapped (read (fun s => Receiver.bind (fun _ => s) binder value name)) idle "tea" k
LEAN

%w[item name].each do |binder|
  body = %(["jam"].map { |#{binder}| a }.first || "")
  bad = binder == "name"
  code = verify(body, "name = \"tea\"\n    pair(name)", "pair(name)", "(#{body.sub('| a }', '| name }')})",
                bad ? "capture name" : nil)
  block = Prism.parse(code).value.breadth_first_search { _1.is_a?(Prism::BlockNode) }
  param = block.parameters.parameters.requireds.fetch(0)
  read = block.body.body.fetch(0)
  abort "unexpected binding" unless read.is_a?(Prism::LocalVariableReadNode) && read.depth == (bad ? 0 : 1)
  proof << <<~LEAN
    example : #{bad ? "¬ " : ""}safe #{Certificate.name(read.name.to_s)} #{Certificate.name(param.name.to_s)} := by
      unfold safe
      rw [block_read_iff (fun s _ => s)]
      simp [idle]
  LEAN
end

%w[other name].each do |writer|
  run = "name = \"tea\"\n    change = -> { #{writer} = \"jam\"; \"\" }\n    pair(name, change)"
  verify("b.call + a", run, "pair(name, change)", "(change.call + name)", writer == "name" ? "delay" : nil,
         args: "a, b", type: "(String, ^() -> String) -> String")
end

verify("-> { a }", "name = \"tea\"\n    read = pair(name)\n    name = \"jam\"\n    read.call",
       "pair(name)", "(-> { name })", "delay", type: "(String) -> ^() -> String")

write = '["jam"].map { |x| a = x }.first || ""'
code = verify(write, "a = \"tea\"\n    pair(\"coffee\")\n    a", 'pair("coffee")', "(#{write})", "sets a local")
target = Prism.parse(code).value.breadth_first_search { _1.is_a?(Prism::LocalVariableWriteNode) && _1.depth == 1 }
abort "expected a captured write" unless target.name == :a
proof << <<~LEAN
  example : Receiver.bind (fun _ => "tea") #{Certificate.name(target.name.to_s)} "jam" ≠ (fun _ => "tea") := by
    rw [Ne, block_write_iff]
    decide
LEAN
DirectShop.replay(proof, true)
puts "Refused two delayed reads, a captured read and an escaped write. Preserved two independent reads."
