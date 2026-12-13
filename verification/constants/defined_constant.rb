# frozen_string_literal: true

# The value of a constant may equal a literal while defined? distinguishes them.
require_relative "../support/direct_shop"

#: (String source) -> String
def query(source)
  parsed = Prism.parse(source)
  probes = parsed.value.breadth_first_search_all { _1.is_a?(Prism::DefinedNode) }
  DirectShop.require_shape(parsed.success? && probes.one?)
  node = probes.first.value
  case node
  when Prism::ConstantReadNode, Prism::ConstantPathNode
    DirectShop.require_shape(%w[Ticket LABEL Ticket::LABEL].include?(node.full_name))
    'observed "constant" available'
  when Prism::StringNode, Prism::IntegerNode, Prism::FloatNode, Prism::SymbolNode
    "observed (literalTag .expression) true"
  when Prism::NilNode then "observed (literalTag .nilValue) true"
  when Prism::TrueNode then "observed (literalTag .trueValue) true"
  when Prism::FalseNode then "observed (literalTag .falseValue) true"
  else raise ArgumentError, "unsupported operand"
  end
end

#: (String source) -> untyped
def observe(source)
  shop = Module.new
  shop.module_eval(source)
  shop::Ticket.new.run
end

#: (String literal, String type, String tag, ?extract: bool, ?name: String, ?control: bool) -> String
def verify(literal, type, tag, extract: false, name: "LABEL", control: false)
  body = ->(term) { control ? "[defined?(Ticket), #{term}]" : "defined?(#{term})" }
  header = "# frozen_string_literal: true\nclass Ticket\n"
  plain = "#{header}  def run\n    #{body.call(literal)}\n  end\nend\n"
  named = "#{header}  LABEL = #{literal}\n  def run\n    #{body.call(name)}\n  end\nend\n"
  expected = control ? ["constant", "tea"] : tag
  abort "wrong literal" unless observe(plain) == expected
  abort "wrong constant" unless observe(named) == (control ? expected : "constant")
  unless control
    abort "constant should be absent" unless observe(named.sub("  LABEL = #{literal}\n", "")).nil?
  end
  signature = "class Ticket\n"
  signature += "  LABEL: #{type}\n" unless extract
  signature += "  def run: () -> #{control ? '[String?, String]' : 'String?'}\nend\n"
  source, proposed = extract ? [plain, named] : [named, plain]
  cmd = extract ? ["extract-constant", "lib/ticket.rb:4", literal, "LABEL"] : ["inline-constant", "Ticket::LABEL"]
  actual, rbs = DirectShop.ticket_edit(source, signature, cmd, control ? nil : "defined? observes")
  if control
    abort "unexpected edit" unless actual.lines.reject { _1.strip.empty? }.join == proposed
    declarations = RBS::Parser.parse_signature(rbs).last.first.members.grep(RBS::AST::Declarations::Constant)
    declaration = declarations.find { _1.name.to_s == "LABEL" }
    abort "unexpected signature" unless extract ? declaration&.type&.to_s == "::#{type}" : declaration.nil?
    abort "observation changed" unless observe(actual) == expected
    proposed = actual
  end
  proof = control ? "rfl" : (extract ? "Ne.symm (constant_ne _ _)" : "constant_ne _ _")
  "example (available : Bool) : #{query(source)} #{control ? '=' : '≠'} #{query(proposed)} := #{proof}\n"
end

proofs = ['"tea"', '1', '1.5', ':tea'].zip(%w[String Integer Float Symbol]).flat_map do |literal, type|
  [verify(literal, type, "expression"), verify(literal, type, "expression", extract: true)]
end
%w[nil false true].each { |v| proofs << verify(v, v == "nil" ? "nil" : "bool", v) }
proofs << verify('"tea"', "String", "expression", name: "Ticket::LABEL")
[false, true].each { |extract| proofs << verify('"tea"', "String", "expression", extract: extract, control: true) }
# The project-wide freshness check must also protect an absent name
# elsewhere, even if the literal itself is outside the probe.
source = "class Ticket\n  def run\n    [defined?(LABEL), 1]\n  end\nend\n"
signature = "class Ticket\n  def run: () -> [String?, Integer]\nend\n"
DirectShop.ticket_edit(source, signature, ["extract-constant", "lib/ticket.rb:3", "1", "LABEL"], "LABEL is a constant already")
introduced = source.sub("  def run", "  LABEL = 1\n  def run").sub(", 1]", ", LABEL]")
abort "missing change of availability" unless observe(source) == [nil, 1] && observe(introduced) == ["constant", 1]
proofs << <<~LEAN
  example : #{query(source).sub("available", "false")} ≠ #{query(introduced).sub("available", "true")} := by
    simp [Ne, observed_eq_iff]
LEAN
DirectShop.replay("import Receiver\nopen Receiver.Defined\n" + proofs.join, true)
puts "Refused twelve changes to defined? on constants and literals. Blocked one new binding. Preserved two unrelated probes."
