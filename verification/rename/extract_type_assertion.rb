# frozen_string_literal: true

require_relative "type_applications"

SOURCE = <<~CODE
  class Tray
    def consume(value) = value
    def value
      consume(
        [1] #: Array[String | Integer]
      )
    end
  end
CODE

SIGNATURE = <<~RBS
  class Tray
    def consume: (Array[String | Integer]) -> Array[String | Integer]
    def value: () -> Array[String | Integer]
  end
RBS

# Read types and assertion targets from the checker, independently of
# the editor's planned comment locations.
def observe(dir, text)
  File.write(File.join(dir, "lib/tray.rb"), text)
  scope = Module.new
  scope.module_eval(text)
  raise "unexpected Ruby result" unless scope.const_get(:Tray).new.value == [1]

  checker = Tydy::SteepCalls.new(dir.to_s)
  raise "unexpected Steep diagnostics" unless checker.calls.diagnostics.empty?
  typing = checker.instance_variable_get(:@service).source_files.fetch(Pathname("lib/tray.rb")).typing
  observed = []
  typing.each_typing do |node, type|
    if node.type == :array && node.location.expression.source == "[1]"
      observed << ["array", type.to_s]
    elsif node.type == :assertion
      observed << ["asserted", node.children.first.location.expression.source, type.to_s]
    end
  end
  observed.sort
end

actual, signature = DirectShop.ticket_edit(
  SOURCE, SIGNATURE, ["extract-local", "lib/ticket.rb:5", "[1]", "saved"], nil
)
expected = SOURCE.sub("    consume(\n      [1] #: Array[String | Integer]",
                      "    saved = [1] #: Array[String | Integer]\n    consume(\n      saved")
without_transfer = SOURCE.sub("    consume(\n      [1]", "    saved = [1]\n    consume(\n      saved")
raise "unexpected source edits" unless actual == expected && signature == SIGNATURE
restored, restored_signature = DirectShop.ticket_edit(actual, signature, ["inline-local", "lib/ticket.rb:4"], nil)
raise "unexpected round trip" unless restored == SOURCE && restored_signature == SIGNATURE

original, edited, uncarried, round_trip = Dir.mktmpdir do |dir|
  %w[lib sig].each { Dir.mkdir(File.join(dir, _1)) }
  File.write(File.join(dir, "Steepfile"), "target :lib do\n  signature 'sig'\n  check 'lib'\nend\n")
  File.write(File.join(dir, "sig/tray.rbs"), SIGNATURE)
  [SOURCE, actual, without_transfer, restored].map { observe(dir, _1) }
end

def owners(text)
  factory = Steep::AST::Types::Factory.new(builder: RBS::DefinitionBuilder.new(env: RBS::Environment.new))
  nodes = [Steep::Source.parse(text, path: Pathname("lib/tray.rb"), factory: factory).node]
  kinds = []
  until nodes.empty?
    node = nodes.pop
    next unless node.is_a?(Parser::AST::Node)
    kinds << node.children.first.type.to_s if node.type == :assertion
    nodes.concat(node.children)
  end
  kinds
end

dormant = owners("saved = 1\r\nsaved #: Integer\r\n")
activated = owners("1 #: Integer\r\n")

proof = <<~LEAN
  def original : List (List String) := #{original.to_json}
  def edited : List (List String) := #{edited.to_json}
  def uncarried : List (List String) := #{uncarried.to_json}
  def restored : List (List String) := #{round_trip.to_json}
  def dormant : List String := #{dormant.to_json}
  def activated : List String := #{activated.to_json}
  example : original = [
      ["array", "::Array[(::String | ::Integer)]"],
      ["asserted", "[1]", "::Array[(::String | ::Integer)]"]] := by decide
  example : edited = original ∧ restored = original := by decide
  example : uncarried = [
      ["array", "::Array[::Integer]"],
      ["asserted", "saved", "::Array[(::String | ::Integer)]"]] := by decide
  example : uncarried ≠ original := by decide
  example : dormant = [] ∧ activated = ["int"] := by decide
LEAN
DirectShop.replay(proof, true)
puts "Round-tripped the array's type and assertion target and distinguished the CRLF activation."
