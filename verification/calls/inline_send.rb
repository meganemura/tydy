# frozen_string_literal: true

# Inspect the copied expression independently, including a keyword's
# implicit value. Only execute the generated shop fixtures.
require_relative "../support/direct_shop"

#: (String code, Symbol method) -> String
def operation(code, method)
  parsed = Prism.parse(code)
  DirectShop.require_shape(parsed.success?)
  definitions = parsed.value.statements.body.fetch(0).body.body
  body = definitions.find { _1.name == method }.body.body.last
  nodes = body.breadth_first_search_all do |node|
    (node.is_a?(Prism::CallNode) || node.is_a?(Prism::LocalVariableReadNode)) && node.name == :name
  end
  DirectShop.require_shape(nodes.size == 1)
  node = nodes.first
  name = Certificate.name(node.name.to_s)
  if node.is_a?(Prism::CallNode)
    DirectShop.require_shape((!node.receiver || node.receiver.is_a?(Prism::SelfNode)) && !node.arguments && !node.block)
    "(.send #{name})"
  else
    "(.localRead #{name})"
  end
end

#: (String code) -> [String | singleton(ArgumentError), Integer]
def observe(code)
  shop = Module.new
  shop.module_eval(code)
  ticket = shop::Ticket.new
  result = begin
    ticket.run
  rescue ArgumentError
    ArgumentError
  end
  [result, ticket.instance_variable_get(:@seen)]
end

#: (String expression, ?local: String, ?answer: String) -> String
def verify(expression, local: "name", answer: "jam")
  definition = "  def pair(a)\n    #{expression} + a\n  end\n"
  source = <<~CODE
    class Ticket
      def name
        @seen += 1
        #{answer == "raise" ? "raise ArgumentError" : answer.dump}
      end
      def show(name:)
        name
      end
    #{definition.chomp}
      def run
        @seen = 0
        #{local} = "tea"
        pair("!")
      end
    end
  CODE
  signature = <<~RBS
    class Ticket
      @seen: Integer
      def name: () -> String
      def show: (name: String) -> String
      def pair: (String) -> String
      def run: () -> String
    end
  RBS
  initial = [answer == "raise" ? ArgumentError : "#{answer}!", 1]
  DirectShop.require_shape(operation(source, :pair) == '(.send "name")' && observe(source) == initial)
  expanded = source.sub(definition, "").sub('pair("!")', "(#{expression} + \"!\")")
  bad = local == "name" && ["name", "show(name:)"].include?(expression)
  abort "unexpected effect" unless observe(expanded) == (bad ? ["tea!", 0] : initial)
  Dir.mktmpdir("send") do |dir|
    %w[lib sig].each { Dir.mkdir(File.join(dir, _1)) }
    FileUtils.cp(File.join(__dir__, "../../test/fixtures/shop/Steepfile"), dir)
    ruby = File.join(dir, "lib/ticket.rb")
    rbs = File.join(dir, "sig/ticket.rbs")
    File.write(ruby, source)
    File.write(rbs, signature)
    out = StringIO.new
    status = Tydy::CLI.new(out, $stderr).run(["inline", "Ticket#pair", "--write", "--root", dir, "--checker", "steep"])
    result = JSON.parse(out.string.lines.last).fetch("result")
    actual = File.read(ruby)
    if bad
      abort out.string unless status == 1 && result["verdict"] == "refused" && out.string.include?("bare call to name")
      abort "refusal edited files" unless actual == source && File.read(rbs) == signature
    else
      abort out.string unless status.zero? && result.values_at("verdict", "proof") == %w[written checked]
      abort "unexpected edit" unless actual == expanded && !File.read(rbs).include?("def pair:")
    end
    use = operation(bad ? expanded : actual, :run)
    "example : #{bad ? "¬ " : ""}preserves \"name\" #{use} := by simp [preserves_iff]\n"
  end
end

proofs = [verify("name"), verify("name", answer: "tea"), verify("name", answer: "raise"), verify("show(name:)"),
          verify("name()"), verify("self.name"), verify("name", local: "item"), verify("show(name:)", local: "item")]
DirectShop.replay("import Receiver\nopen Receiver.NameUse\n" + proofs.join, true)
puts "Refused four lost sends, including a lost exception and a change in effects alone. Preserved four controls."
