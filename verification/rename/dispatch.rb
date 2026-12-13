# frozen_string_literal: true

# Lookup distinguishes missing and private methods even when both fail.
require_relative "../support/direct_shop"

ACCESS = { send: :invoke, __send__: :invoke, public_send: :invoke,
           method: :bound, public_method: :bound, instance_method: :unbound, public_instance_method: :unbound }.freeze

#: (String source) -> [Symbol, String]
def query(source)
  parsed = Prism.parse(source)
  calls = parsed.value.breadth_first_search_all { _1.is_a?(Prism::CallNode) && ACCESS.key?(_1.name) }
  DirectShop.require_shape(parsed.success? && calls.one?)
  call = calls.first
  DirectShop.require_shape(!call.block && call.arguments&.arguments&.size == 1)
  DirectShop.require_shape(ACCESS.fetch(call.name) == :unbound ? call.receiver&.slice == "self.class" : !call.receiver)
  key = call.arguments.arguments.first
  DirectShop.require_shape(key.is_a?(Prism::StringNode) || key.is_a?(Prism::SymbolNode))
  [call.name, key.unescaped]
end

# Only the controlled fixture strings below are evaluated.
#: (String source, String target) -> [String, String]
def observe(source, target)
  shop = Module.new
  shop.module_eval(source)
  klass = shop::Ticket
  visibility = if klass.public_method_defined?(target)
                 ".publicMethod"
               elsif klass.private_method_defined?(target)
                 ".privateMethod"
               else
                 ".absent"
               end
  ticket = klass.new
  ticket.instance_variable_set(:@title, "tea")
  result = begin
    ticket.run
  rescue NameError => e
    abort "wrong lookup" unless e.name.to_s == target
    kind = { NoMethodError => ".noMethodError", NameError => ".nameError" }.fetch(e.class)
    reason = case e.original_message
             when /undefined method/ then ".missing"
             when /private/ then ".privateMethod"
             else raise
             end
    return [visibility, ".failure #{kind} #{reason}"]
  end
  access, value = case result
                  when Method then [".bound", result.call]
                  when UnboundMethod then [".unbound", result.bind_call(ticket)]
                  else [".invoke", result]
                  end
  abort "wrong body" unless value == "tea"
  [visibility, ".success #{access}"]
end

#: (bool extract, Symbol operation, String target) -> String
def verify(extract, operation, target)
  receiver = ACCESS.fetch(operation) == :unbound ? "self.class." : ""
  key = extract ? target.dump : ":#{target}"
  code = <<~CODE
    class Ticket
      def label
        @title
      end
      def run
        #{receiver}#{operation}(#{key})
      end
    end
  CODE
  sig = "class Ticket\n  @title: String?\n  def label: () -> String?\n  def run: () -> untyped\nend\n"
  public_only = operation.to_s.start_with?("public_")
  changed = target == "title"
  reason = public_only ? "private instead of missing" : "new private method title"
  proposed = DirectShop.private_title(code, sig, extract, changed ? reason : nil)
  abort "query changed" unless query(code) == [operation, target] && query(proposed) == query(code)
  original, before = observe(code, target)
  current, after = observe(proposed, target)
  abort "unexpected observation" unless (before != after) == changed
  call = "dispatch .#{ACCESS.fetch(operation)} #{public_only}"
  site = Certificate.name(target)
  <<~LEAN
    example (own inherited : Methods) (fresh : own "title" = .absent) (free : inherited "title" = .absent) :
        let old := #{call} (lookup own inherited #{site} true)
        let new := #{call} (lookup (Receiver.bind own "title" .privateMethod) inherited #{site} true)
        (old = new ↔ #{!changed} = true) ∧
        (exceptionClass old = exceptionClass new ↔ #{public_only || !changed} = true) := by
      obtain ⟨exactLookup, weak⟩ := dispatch_iff own inherited "title" #{site} .#{ACCESS.fetch(operation)} #{public_only} fresh free
      dsimp only
      rw [exactLookup, weak]
      decide
    example : #{call} #{original} = #{before} ∧ #{call} #{current} = #{after} := by decide
    example : exceptionClass (#{before}) #{public_only || !changed ? '=' : '≠'}
        exceptionClass (#{after}) := by decide
  LEAN
end

proofs = [false, true].flat_map do |extract|
  ACCESS.keys.map { verify(extract, _1, "title") } +
    %i[send public_method].map { verify(extract, _1, "label") }
end
DirectShop.replay("import Receiver\nopen Receiver.Reflection\n" + proofs.join, true)
puts "Preserved four unrelated lookups. Refused eight new successes and six changes of failure reason."
