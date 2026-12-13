# frozen_string_literal: true

# Compare the local at a send with the reaching assignments, including
# the path where the name still comes from an unknown method parameter.
require_relative "../support/direct_shop"

#: (String code) -> [String, Symbol, Integer]
def history(code)
  parsed = Prism.parse(code)
  runs = parsed.value.breadth_first_search_all { _1.is_a?(Prism::DefNode) && _1.name == :run }
  DirectShop.require_shape(parsed.success? && runs.one?)
  statements = runs.first.body.body.dup
  send = statements.pop
  DirectShop.require_shape(send.is_a?(Prism::CallNode) && %w[send(key) send(saved)].include?(send.slice) &&
                           send.arguments.arguments.first.is_a?(Prism::LocalVariableReadNode))
  local = send.arguments.arguments.first.name
  guards = 0
  writes = statements.map do |statement|
    guarded = statement.is_a?(Prism::IfNode) || statement.is_a?(Prism::UnlessNode)
    if guarded
      other = statement.is_a?(Prism::IfNode) ? statement.subsequent : statement.else_clause
      DirectShop.require_shape(!other && statement.predicate.slice == "flag" && statement.statements.body.one?)
      guards += 1
      condition = statement.is_a?(Prism::IfNode) ? "flag" : "(!flag)"
      statement = statement.statements.body.fetch(0)
    end
    DirectShop.require_shape(statement.is_a?(Prism::LocalVariableWriteNode) && %i[key saved].include?(statement.name))
    dst = Certificate.name(statement.name.to_s)
    value = statement.value
    if value.is_a?(Prism::LocalVariableReadNode)
      DirectShop.require_shape(!guarded && %i[key saved].include?(value.name))
      ".copy #{dst} #{Certificate.name(value.name.to_s)}"
    else
      DirectShop.require_shape(value.is_a?(Prism::SymbolNode))
      literal = Certificate.name(value.unescaped)
      guarded ? ".guarded #{dst} #{literal} #{condition}" : ".set #{dst} #{literal}"
    end
  end
  # One guard suffices to realize every independent branch in each fixture.
  DirectShop.require_shape(guards <= 1)
  ["([#{writes.join(', ')}] : List (Statement String))", local, send.location.start_line]
end

#: (String code, Integer line, Symbol local) -> Hash[[Symbol, bool], [Hash[Symbol, Symbol], untyped]]
def observe(code, line, local)
  shop = Module.new
  shop.module_eval(code)
  ticket = shop::Ticket.new
  ticket.instance_variable_set(:@title, "tea")
  %i[label title].product([false, true]).to_h do |input, flag|
    names = []
    trace = TracePoint.new(:line) do |e|
      next unless e.self.equal?(ticket) && e.method_id == :run && e.lineno == line
      names << [:key, local].uniq.to_h { [_1, e.binding.local_variable_get(_1)] }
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

#: (bool extract, Symbol verdict, Array[String] statements, ?Symbol subject) -> String
def verify(extract, verdict, statements, subject = :key)
  code = "class Ticket\n  def label\n    @title\n  end\n  def run(key, flag)\n"
  code += statements.map { "    #{_1}\n" }.join + "    send(#{subject})\n  end\nend\n"
  sig = "class Ticket\n  @title: String?\n  def label: () -> String?\n  def run: (Symbol, bool) -> untyped\nend\n"
  reason = { preserved: nil, changed: "send may observe the new private method title", unknown: "whose method name is unknown" }
  proposed = DirectShop.private_title(code, sig, extract, reason.fetch(verdict))
  writes, local, line = history(code)
  after_writes, after_local, after_line = history(proposed)
  abort "different assignments" unless writes == after_writes && local == after_local
  before = observe(code, line, local)
  after = observe(proposed, after_line, local)
  abort "unexpected comparison" unless (before == after) == (verdict == :preserved)
  proof = <<~LEAN
    example (flag : Bool) : check (project #{writes}.reverse #{Certificate.name(local.to_s)}).1 "title" = .#{verdict} := by
      cases flag <;> decide
  LEAN
  before.each do |(input, flag), (names, result)|
    abort "unexpected dispatch" unless result == (names.fetch(local) == :title ? :missing : "tea") && after[[input, flag]] == [names, "tea"]
    program = writes.gsub("flag", flag.to_s)
    names.each do |key, observed|
      proof += <<~LEAN
        example : (#{program}.foldl execute (fun _ => none) #{Certificate.name(key.to_s)}).getD
            #{Certificate.name(input.to_s)} = #{Certificate.name(observed.to_s)} := by
          rw [← project_eq]
          decide
      LEAN
    end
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
    verify(extract, :unknown, ["key = :label if flag"]),
    verify(extract, :changed, ["key = :title", "saved = key", "key = :label"], :saved),
    verify(extract, :preserved, ["key = :label", "saved = key", "key = :title"], :saved),
    verify(extract, :preserved, ["key = :title", "saved = key", "saved = :label"], :saved),
    verify(extract, :changed, ["key = :label", "key = :title if flag", "saved = key", "key = :label"], :saved),
    verify(extract, :unknown, ["saved = key", "key = :label"], :saved)
  ]
end
DirectShop.replay("import LocalDispatch\nopen LocalDispatch\n" + proofs.join, true)
puts "Compared 136 local values per version. Preserved eight edits, refused ten changed and six unresolved lookups."
