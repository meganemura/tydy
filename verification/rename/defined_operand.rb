# frozen_string_literal: true

# A direct defined? operand can be inspected without running its expression.
require_relative "direct_shop"

#: (String code) -> [String | singleton(ArgumentError), Integer]
def observe(code)
  shop = Module.new
  shop.module_eval(code)
  ticket = shop::Ticket.new
  result = begin
    ticket.run("tea")
  rescue ArgumentError
    ArgumentError
  end
  [result, ticket.instance_variable_get(:@count)]
end

# Extract only the three direct operands in the Lean model.
#: (String code) -> String
def operand(code)
  parsed = Prism.parse(code)
  probes = parsed.value.breadth_first_search_all { _1.is_a?(Prism::DefinedNode) }
  DirectShop.require_shape(parsed.success? && probes.one?)
  node = probes.first.value
  case node
  when Prism::LocalVariableReadNode
    ".variableRead #{Certificate.name(node.name.to_s)}"
  when Prism::StringNode
    ".literal #{Certificate.name(node.unescaped)}"
  when Prism::CallNode
    DirectShop.require_shape(!node.receiver && !node.arguments && !node.block)
    ".bareCall #{Certificate.name(node.name.to_s)}"
  else
    raise ArgumentError, "unsupported operand"
  end
end

#: (Symbol operation, String value, ?raises: bool) -> String
def verify(operation, value, raises: false)
  local = operation != :inline
  immediate = %i[whole ordinary].include?(operation)
  definition = "  def probe(name)\n    defined?(name)\n  end\n"
  source = <<~CODE
    # frozen_string_literal: true
    class Ticket
      def value
        @count += 1
        #{raises ? "raise ArgumentError" : '"tea"'}
      end
  CODE
  source += definition unless local
  source += "  def run(label)\n    @count = 0\n"
  line = source.lines.size + 1
  expression = local ? "name = #{value}\n    defined?(name)" : "probe(#{value})"
  source += "    #{expression}\n  end\nend\n"
  signature = "class Ticket\n  @count: Integer\n  def value: () -> String\n"
  signature += "  def probe: (String) -> String?\n" unless local
  signature += "  def run: (String) -> String?\nend\n"
  probe = "defined?(#{value})"
  site = "lib/ticket.rb:#{line}"
  if immediate
    term = operation == :whole ? probe : value
    source = source.sub(expression, "return #{term}")
    expected = source.sub("return #{term}", "name = #{term}\n    return name")
    command = ["extract-local", site, term, "name"]
    unchanged = true
    before = operation == :whole ? ["method", 0] : [raises ? ArgumentError : "tea", 1]
    abort "unexpected observation" unless observe(source) == before
  else
    expanded = source.sub(definition, "").sub(expression, local ? probe : "(#{probe})")
    unchanged = value == "label"
    before = [raises ? ArgumentError : "local-variable", value == "value" ? 1 : 0]
    tag = { "label" => "local-variable", "value" => "method", '"tea"' => "expression" }.fetch(value)
    abort "unexpected observation" unless observe(source) == before && observe(expanded) == [tag, 0]
    if operation == :extract
      command = ["extract-local", site, value, "name"]
      source, expected = expanded, source
    else
      command = local ? ["inline-local", site] : ["inline", "Ticket#probe"]
      expected = expanded
    end
  end
  Dir.mktmpdir("operand") do |dir|
    %w[lib sig].each { Dir.mkdir(File.join(dir, _1)) }
    FileUtils.cp(File.join(__dir__, "../../test/fixtures/shop/Steepfile"), dir)
    ruby = File.join(dir, "lib/ticket.rb")
    rbs = File.join(dir, "sig/ticket.rbs")
    File.write(ruby, source)
    File.write(rbs, signature)
    out = StringIO.new
    status = Tydy::CLI.new(out, $stderr).run([*command, "--write", "--root", dir, "--checker", "steep"])
    result = JSON.parse(out.string.lines.last).fetch("result")
    actual = File.read(ruby)
    if unchanged
      abort out.string unless status.zero? && result.values_at("verdict", "proof") == %w[written checked]
      abort "unexpected edit" unless actual == expected && observe(actual) == before
    else
      abort out.string unless status == 1 && result["verdict"] == "refused" && out.string.include?("defined? observes")
      abort "refusal edited files" unless source == actual && signature == File.read(rbs)
    end
    if immediate
      result = operation == :whole ? "expanded _existsAt s (#{operand(actual)})" : 'eval m env s (.call (.read "self") "value" .nil)'
      return <<~LEAN
        example {S E : Type} (m : Model (Option String) S E) (env : String → Option String)
            (s : S) (_existsAt : String → Bool) :
            (step (#{result}) fun v t => eval m (Receiver.bind env "name" v) t (.read "name")) = #{result} :=
          immediate_return m env "name" _
      LEAN
    end
    op = operand(operation == :extract ? source : expected)
    lhs = "saved m env s (#{op})"
    rhs = "expanded existsAt s (#{op})"
    lhs, rhs = rhs, lhs if operation == :extract
    <<~LEAN
      example {V S E : Type} (m : Model V S E) (env : String → V) (s : S) (existsAt : String → Bool) :
          #{lhs} #{unchanged ? "=" : "≠"} #{rhs} := by
        #{operation == :extract ? 'symm' : ''}
        simp [saved_iff]
    LEAN
  end
end

proofs = %i[inline inline_local extract].flat_map { |op| [verify(op, "label"), verify(op, '"tea"')] }
%i[inline_local extract whole ordinary].each do |op|
  proofs << verify(op, "value") << verify(op, "value", raises: true)
end
DirectShop.replay("import Receiver\nopen Receiver Receiver.Defined\n" + proofs.join, true)
puts "Preserved three local aliases and four immediate returns. Refused seven edits that change a defined? observation."
