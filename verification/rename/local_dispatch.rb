# frozen_string_literal: true

# Compare the local at a send with the reaching assignments, including
# the path where the name still comes from an unknown method parameter.
require_relative "direct_shop"

#: (String code) -> [String, Array[bool], Integer]
def history(code)
  parsed = Prism.parse(code)
  runs = parsed.value.breadth_first_search_all { _1.is_a?(Prism::DefNode) && _1.name == :run }
  DirectShop.require_shape(parsed.success? && runs.one?)
  statements = runs.first.body.body.dup
  send = statements.pop
  DirectShop.require_shape(send.is_a?(Prism::CallNode) && send.slice == "send(key)" &&
                           send.arguments.arguments.first.is_a?(Prism::LocalVariableReadNode))
  guards = []
  writes = statements.reverse.map do |statement|
    guarded = statement.is_a?(Prism::IfNode) || statement.is_a?(Prism::UnlessNode)
    if guarded
      other = statement.is_a?(Prism::IfNode) ? statement.subsequent : statement.else_clause
      DirectShop.require_shape(!other && statement.predicate.slice == "flag" && statement.statements.body.one?)
      guards << statement.is_a?(Prism::IfNode)
      statement = statement.statements.body.fetch(0)
    end
    DirectShop.require_shape(statement.is_a?(Prism::LocalVariableWriteNode) && statement.name == :key &&
                             statement.value.is_a?(Prism::SymbolNode))
    ".#{guarded ? 'guarded' : 'set'} #{Certificate.name(statement.value.unescaped)}"
  end
  # One guard suffices to realize every independent branch in each fixture.
  DirectShop.require_shape(guards.size <= 1)
  ["[#{writes.join(', ')}]", guards, send.location.start_line]
end

#: (String code, Integer line) -> Hash[[Symbol, bool], [Symbol, untyped]]
def observe(code, line)
  shop = Module.new
  shop.module_eval(code)
  ticket = shop::Ticket.new
  ticket.instance_variable_set(:@title, "tea")
  %i[label title].product([false, true]).to_h do |input, flag|
    names = []
    trace = TracePoint.new(:line) do |e|
      names << e.binding.local_variable_get(:key) if e.self.equal?(ticket) && e.method_id == :run && e.lineno == line
    end
    result = begin
      trace.enable { ticket.run(input, flag) }
    rescue NoMethodError => e
      raise unless e.name == :title
      :missing
    end
    abort "expected one send" unless names.one?
    [[input, flag], [names.first, result]]
  end
end

#: (bool extract, Symbol verdict, Array[String] statements) -> String
def verify(extract, verdict, statements)
  code = "class Ticket\n  def label\n    @title\n  end\n  def run(key, flag)\n"
  code += statements.map { "    #{_1}\n" }.join + "    send(key)\n  end\nend\n"
  sig = "class Ticket\n  @title: String?\n  def label: () -> String?\n  def run: (Symbol, bool) -> untyped\nend\n"
  reason = { preserved: nil, changed: "send may observe the new private method title", unknown: "whose method name is unknown" }
  proposed = DirectShop.private_title(code, sig, extract, reason.fetch(verdict))
  writes, guards, line = history(code)
  after_writes, after_guards, after_line = history(proposed)
  abort "different assignments" unless writes == after_writes && guards == after_guards
  before = observe(code, line)
  after = observe(proposed, after_line)
  abort "unexpected comparison" unless (before == after) == (verdict == :preserved)
  proof = "example : check #{writes} \"title\" = .#{verdict} := by decide\n"
  before.each do |(input, flag), (name, result)|
    abort "unexpected dispatch" unless result == (name == :title ? :missing : "tea") && after[[input, flag]] == [name, "tea"]
    bits = guards.map { _1 == flag }.join(", ")
    proof += "example : (LocalDispatch.read #{writes} [#{bits}]).getD #{Certificate.name(input.to_s)} = #{Certificate.name(name.to_s)} := by decide\n"
  end
  proof
end

proofs = [false, true].flat_map do |extract|
  [
    verify(extract, :changed, ["key = :title"]),
    verify(extract, :preserved, ["key = :title", "key = :label"]),
    verify(extract, :changed, ["key = :title", "key = :label if flag"]),
    verify(extract, :changed, ["key = :label", "key = :title unless flag"]),
    verify(extract, :preserved, ["key = :label", "key = :label if flag"]),
    verify(extract, :unknown, []),
    verify(extract, :unknown, ["key = :label if flag"])
  ]
end
DirectShop.replay("import LocalDispatch\nopen LocalDispatch\n" + proofs.join, true)
puts "Compared 56 local reads per version. Preserved four edits, refused six changed and four unresolved lookups."
