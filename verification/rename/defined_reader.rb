# frozen_string_literal: true

# Adding a reader can change an unedited probe. Keep the probe separate
# from the ordinary read, which returns nil for two distinct states.
require_relative "direct_shop"

#: (String code, String reader) -> String
def probe(code, reader)
  parsed = Prism.parse(code)
  probes = parsed.value.breadth_first_search_all { _1.is_a?(Prism::DefinedNode) }
  DirectShop.require_shape(parsed.success? && probes.one?)
  node = probes.first.value
  case node
  when Prism::InstanceVariableReadNode
    DirectShop.require_shape(node.name.to_s == "@#{reader}")
    ".field"
  when Prism::CallNode
    DirectShop.require_shape(!node.receiver && !node.arguments && !node.block)
    ".send #{Certificate.name(node.name.to_s)}"
  when Prism::LocalVariableReadNode then ".localRead"
  else raise ArgumentError, "unsupported probe"
  end
end

#: (String code, String reader, bool local, bool introduced) -> Array[String?]
def observe(code, reader, local, introduced)
  shop = Module.new
  shop.module_eval(code)
  klass = shop::Ticket
  abort "unexpected visibility" unless klass.private_method_defined?(reader) == introduced
  ticket = klass.new
  [nil, nil, "tea"].each_with_index.map do |value, i|
    ticket.instance_variable_set("@#{reader}", value) unless i.zero?
    abort "read changed" unless ticket.label.equal?(value)
    tag = local ? ticket.run("jam") : ticket.run
    abort "binding changed" unless ticket.instance_variable_defined?("@#{reader}") == !i.zero?
    tag
  end
end

#: (String operand, Array[String?] before, Array[String?] after, ?local: bool) -> String
def verify(operand, before, after, local: false)
  code = <<~CODE
    class Ticket
      def label
        @title
      end
      def run#{local ? "(title)" : ""}
        defined?(#{operand})
      end
    end
  CODE
  sig = "class Ticket\n  @title: String?\n  def label: () -> String?\n  def run: (#{local ? 'String' : ''}) -> String?\nend\n"
  proposed = code.gsub("@title", "title").sub(/end\n\z/, "\n  private\n\n  def title\n    @title\n  end\nend\n")
  safe = before == after
  actual, rbs = DirectShop.ticket_edit(code, sig, %w[encapsulate Ticket @title], safe ? nil : "defined? observes")
  if safe
    abort "unexpected edit" unless actual == proposed && rbs.include?("private def title: () -> ::String?")
    proposed = actual
  end
  names = Prism.parse(proposed).value.breadth_first_search_all { _1.is_a?(Prism::DefNode) }.map(&:name)
  DirectShop.require_shape(names == %i[label run title])
  reader = names.last.to_s
  abort "unexpected observations" unless observe(code, reader, local, false) == before &&
                                         observe(proposed, reader, local, true) == after
  name = Certificate.name(reader)
  <<~LEAN
    example {V : Type} (slot : Slot V) (methods : String → Bool) (fresh : methods #{name} = false) :
        inspect slot methods (#{probe(code, reader)}) #{safe ? '=' : '≠'}
          inspect slot (Receiver.bind methods #{name} true) (#{probe(proposed, reader)}) := by
      have h := reader_iff slot methods #{name} fresh (#{probe(code, reader)})
      simp [replaceField] at h
      exact h
  LEAN
end

method_tags = ["method"] * 3
local_tags = ["local-variable"] * 3
proofs = [
  verify("@title", [nil, "instance-variable", "instance-variable"], method_tags),
  verify("title", [nil] * 3, method_tags),
  verify("title()", [nil] * 3, method_tags),
  verify("title", local_tags, local_tags, local: true),
  verify("label", method_tags, method_tags)
]
DirectShop.replay("import Receiver\nopen Receiver.Defined\n" + proofs.join, true)
puts "Preserved two unrelated probes. Refused one field rewrite and two newly available sends."
