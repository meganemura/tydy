# frozen_string_literal: true

# Adding a private method can change an unedited probe. Keep the probes separate
# from the ordinary read, which returns nil for two distinct states.
require_relative "direct_shop"

#: (String code, String reader) -> String
def probe(code, reader)
  parsed = Prism.parse(code)
  probes = parsed.value.breadth_first_search_all { _1.is_a?(Prism::DefinedNode) }
  DirectShop.require_shape(parsed.success? && probes.size == 2)
  items = probes.sort_by { _1.location.start_offset }.map do |operand|
    node = operand.value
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
  "[#{items.join(', ')}]"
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
    abort "first probe changed" unless ticket.known == "method"
    tag = local ? ticket.run("jam") : ticket.run
    abort "binding changed" unless ticket.instance_variable_defined?("@#{reader}") == !i.zero?
    tag
  end
end

#: (bool extract, String operand, Array[String?] before, Array[String?] after, ?local: bool) -> String
def verify(extract, operand, before, after, local: false)
  code = <<~CODE
    class Ticket
      def label
        @title
      end
      def known
        defined?(label)
      end
      def run#{local ? "(title)" : ""}
        defined?(#{operand})
      end
    end
  CODE
  sig = "class Ticket\n  @title: String?\n  def label: () -> String?\n  def known: () -> String?\n  def run: (#{local ? 'String' : ''}) -> String?\nend\n"
  if extract
    cmd = %w[extract lib/ticket.rb:3 title]
    proposed = code.sub("    @title", "    title\n  end\n\n  private def title\n    @title")
    signature = "private def title: () -> (::String | nil)"
  else
    cmd = %w[encapsulate Ticket @title]
    proposed = code.gsub("@title", "title").sub(/end\n\z/, "\n  private\n\n  def title\n    @title\n  end\nend\n")
    signature = "private def title: () -> ::String?"
  end
  safe = before == after
  actual, rbs = DirectShop.ticket_edit(code, sig, cmd, safe ? nil : "defined? observes")
  if safe
    abort "unexpected edit" unless actual == proposed && rbs.include?(signature)
    abort "other declarations changed" unless rbs.lines.reject { _1.include?(signature) }.join == sig
    proposed = actual
  end
  names = Prism.parse(proposed).value.breadth_first_search_all { _1.is_a?(Prism::DefNode) }.map(&:name)
  DirectShop.require_shape(names.sort == %i[known label run title])
  reader = (names - %i[known label run]).fetch(0).to_s
  abort "unexpected observations" unless observe(code, reader, local, false) == before &&
                                         observe(proposed, reader, local, true) == after
  name = Certificate.name(reader)
  old = probe(code, reader)
  new_probes = probe(proposed, reader)
  <<~LEAN
    example {V : Type} (slot : Slot V) (methods : String → Bool) (fresh : methods #{name} = false) :
        (#{old} : List ReaderProbe).map (inspect slot methods) #{safe ? '=' : '≠'}
          (#{new_probes} : List ReaderProbe).map (inspect slot (Receiver.bind methods #{name} true)) := by
      have h := probes_iff slot methods #{name} fresh #{!extract} #{old}
      have shape : (#{old} : List ReaderProbe).map (if #{!extract} then replaceField #{name} else id) =
          #{new_probes} := by decide
      rw [shape] at h
      rw [#{safe ? '' : 'Ne, '}h]
      decide
  LEAN
end

method_tags = ["method"] * 3
local_tags = ["local-variable"] * 3
field_tags = [nil, "instance-variable", "instance-variable"]
proofs = [false, true].flat_map do |extract|
  [
    verify(extract, "@title", field_tags, extract ? field_tags : method_tags),
    verify(extract, "title", [nil] * 3, method_tags),
    verify(extract, "title()", [nil] * 3, method_tags),
    verify(extract, "title", local_tags, local_tags, local: true),
    verify(extract, "label", method_tags, method_tags)
  ]
end
DirectShop.replay("import Receiver\nopen Receiver.Defined\n" + proofs.join, true)
puts "Compared ten probe lists. Preserved five and refused one field rewrite and four newly available sends."
