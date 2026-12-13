# frozen_string_literal: true

require_relative "type_applications"

def attached_methods(source)
  factory = Steep::AST::Types::Factory.new(builder: RBS::DefinitionBuilder.new(env: RBS::Environment.new))
  source_node = Steep::Source.parse(source, path: Pathname("lib/tray.rb"), factory: factory).node
  nodes = [source_node]
  names = []
  until nodes.empty?
    node = nodes.pop
    next unless node.is_a?(Parser::AST::Node)
    names << node.children.fetch(0).children.fetch(1).to_s if node.type == :tapp
    nodes.concat(node.children)
  end
  names
end

source = <<~CODE
  class Tray
    def pick = nil
    def use(token) = token
    def value
      use(
        pick() # $ String
      )
    end
  end
CODE
signature = <<~RBS
  class Tray
    def pick: [T] () -> nil
    def use: (nil) -> nil
    def value: () -> nil
  end
RBS
without_transfer = source.sub("    use(\n      pick()", "    saved = pick()\n    use(\n      saved")
expected = source.sub("    use(\n      pick() # $ String", "    saved = pick() # $ String\n    use(\n      saved")

abort "usage: extract_type_arguments.rb [--emit]" unless [[], ["--emit"]].include?(ARGV)
actual, after_signature = DirectShop.ticket_edit(
  source, signature, ["extract-local", "lib/ticket.rb:6", "pick()", "saved"], nil
)
raise "unexpected source edits" unless actual == expected && after_signature == signature
restored, restored_signature = DirectShop.ticket_edit(actual, after_signature, ["inline-local", "lib/ticket.rb:5"], nil)
raise "unexpected round trip" unless restored == source && restored_signature == signature

observations = Dir.mktmpdir do |dir|
  %w[lib sig].each { Dir.mkdir("#{dir}/#{_1}") }
  File.write("#{dir}/Steepfile", "target :lib do\n  signature 'sig'\n  check 'lib'\nend\n")
  File.write("#{dir}/sig/tray.rbs", signature)
  [source, actual, without_transfer, restored].map do |text|
    scope = Module.new
    scope.module_eval(text)
    raise "different Ruby result" unless scope.const_get(:Tray).new.value.nil?
    File.write("#{dir}/lib/tray.rb", text)
    TypeApplications.observe_all(dir)
  end
end

proof = <<~LEAN
  import TypeArguments
  def original : List (List String) := #{observations[0].to_json}
  def actual : List (List String) := #{observations[1].to_json}
  def uncarried : List (List String) := #{observations[2].to_json}
  def restored : List (List String) := #{observations[3].to_json}
  def owners : List (List String) := #{[source, actual, restored, without_transfer].map { attached_methods(_1) }.to_json}
  def originalBytes : List UInt8 := #{source.bytes.to_json}
  def restoredBytes : List UInt8 := #{restored.bytes.to_json}
  example : original = [["::String"]] ∧ actual = original ∧ restored = original := by decide
  example : originalBytes = restoredBytes := by decide
  example : owners = [["pick"], ["pick"], ["pick"], []] := by decide
  example : uncarried = [] ∧ uncarried ≠ original := by decide
LEAN
DirectShop.replay(proof, true)
puts ARGV.empty? ? "Round-tripped the Ruby bytes and kept the resolved String argument through both edits." : proof
