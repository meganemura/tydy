# frozen_string_literal: true

# A method accepting both argument forms can silently take its default.
require_relative "../support/direct_shop"

# Extract one supplied value from the original or rewritten expression.
#: (String code, Symbol method, Symbol expected) -> String
def slot(code, method, expected)
  parsed = Prism.parse(code)
  DirectShop.require_shape(parsed.success?)
  definitions = parsed.value.statements.body.fetch(0).body.body
  body = definitions.find { _1.name == method }.body.body.last
  if body.is_a?(Prism::CallNode)
    DirectShop.require_shape(body.name == :show && !body.receiver && !body.block && body.arguments.arguments.one?)
    value = body.arguments.arguments.fetch(0)
    role = ".positional"
    container = value if value.is_a?(Prism::KeywordHashNode)
  else
    DirectShop.require_shape(body.is_a?(Prism::HashNode))
    container = body
  end
  if container
    entry = container.elements.fetch(0)
    DirectShop.require_shape(container.elements.one? && entry.is_a?(Prism::AssocNode) && entry.key.is_a?(Prism::SymbolNode))
    kind = container.is_a?(Prism::HashNode) ? "entry" : "keyword"
    role = "(.#{kind} #{Certificate.name(entry.key.unescaped)})"
    value = entry.value
    value = value.value if value.is_a?(Prism::ImplicitNode)
  end
  if expected == :literal
    DirectShop.require_shape(value.is_a?(Prism::StringNode) && value.unescaped == "tea")
  else
    DirectShop.require_shape(value.is_a?(Prism::LocalVariableReadNode) && value.name == expected)
  end
  role
end

#: (String code, String input) -> String
def observe(code, input)
  shop = Module.new
  shop.module_eval(code)
  result = shop::Ticket.new.run(input)
  result.is_a?(Hash) ? result.fetch(:name) : result
end

#: (String body, bool local, ?literal: bool) -> String
def verify(body, local, literal: false)
  type = body.start_with?("{") ? "Hash[Symbol, String]" : "String"
  argument = literal ? '"tea"' : "label"
  source = +<<~CODE
    # frozen_string_literal: true
    class Ticket
      def show(data = "jam", name: "none")
        name
      end
  CODE
  source << "  def pair(name)\n    #{body}\n  end\n" unless local
  source << "  def run(label)\n"
  line = source.lines.size + 1
  source << (local ? "    name = #{argument}\n    #{body}\n" : "    pair(#{argument})\n")
  source << "  end\nend\n"
  signature = +"class Ticket\n  def show: (?String, ?name: String) -> String\n"
  signature << "  def pair: (String) -> #{type}\n" unless local
  signature << "  def run: (String) -> #{type}\nend\n"

  Dir.mktmpdir("keyword") do |dir|
    %w[lib sig].each { Dir.mkdir(File.join(dir, _1)) }
    FileUtils.cp(File.join(__dir__, "../../test/fixtures/shop/Steepfile"), dir)
    ruby = File.join(dir, "lib/ticket.rb")
    rbs = File.join(dir, "sig/ticket.rbs")
    File.write(ruby, source)
    File.write(rbs, signature)
    command = local ? ["inline-local", "lib/ticket.rb:#{line}"] : ["inline", "Ticket#pair"]
    out = StringIO.new
    status = Tydy::CLI.new(out, $stderr).run([*command, "--write", "--root", dir, "--checker", "steep"])
    result = JSON.parse(out.string.lines.last).fetch("result")
    abort out.string unless status.zero? && result.values_at("verdict", "proof") == %w[written checked]
    actual = File.read(ruby)
    expected = literal ? :literal : :label
    before = slot(source, local ? :run : :pair, :name)
    after = slot(actual, :run, expected)
    input = String.new("tea")
    [source, actual].each do |code|
      value = observe(code, input)
      abort "lost value" unless value == input && (literal || value.equal?(input))
    end
    proof = +"example {V : Type} (x : V) : supplied #{before} x = supplied #{after} x := (supplied_iff _ _ _ _).mpr ⟨rfl, rfl⟩\n"
    if body.start_with?("show")
      mutant = actual.sub("show(name: #{argument})", "show(#{argument})")
      abort "expected keyword default" unless observe(mutant, input) == "none"
      changed = slot(mutant, :run, expected)
      proof << "example {V : Type} (x : V) : supplied #{before} x ≠ supplied #{changed} x := by simp [supplied_iff]\n"
    end
    proof
  end
end

proofs = [false, true].flat_map do |local|
  [verify("show(name:)", local), verify("show(name:)", local, literal: true),
   verify("show(name: name)", local), verify("{name:}", local)]
end
DirectShop.replay("import ArgumentOrder\nopen ArgumentOrder\n" + proofs.join, true)
puts "Preserved eight keyword and hash bindings. Six positional mutations selected the default."
