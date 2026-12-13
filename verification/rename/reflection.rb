# frozen_string_literal: true

# The two reflection calls use their second argument for different purposes.
require_relative "../support/direct_shop"

#: (String code) -> [String, String]
def query(code)
  tree = Prism.parse(code)
  calls = tree.value.breadth_first_search_all do |node|
    node.is_a?(Prism::CallNode) && %i[respond_to? private_method_defined?].include?(node.name)
  end
  DirectShop.require_shape(tree.success? && calls.one?)
  call = calls.first
  responds = call.name == :respond_to?
  DirectShop.require_shape(responds ? !call.receiver : call.receiver&.slice == "self.class")
  args = call.arguments.arguments
  key, flag = args
  DirectShop.require_shape((1..2).cover?(args.length) && !call.block &&
                           (key.is_a?(Prism::SymbolNode) || key.is_a?(Prism::StringNode)))
  mode = case flag
         when nil then responds ? ".off" : ".on"
         when Prism::FalseNode, Prism::NilNode then ".off"
         when Prism::TrueNode then ".on"
         when Prism::LocalVariableReadNode
           DirectShop.require_shape(flag.name == :flag)
           ".input"
         else raise ArgumentError, "unsupported flag"
         end
  [Certificate.name(key.unescaped), "#{responds ? '.responds' : '.privateDefined'} #{mode}"]
end

#: (String code) -> Array[bool]
def observe(code)
  shop = Module.new
  shop.module_eval(code)
  ticket = shop::Ticket.new
  ticket.instance_variable_set(:@title, "tea")
  abort "ordinary read changed" unless ticket.label == "tea"
  [ticket.run(false), ticket.run(true)]
end

#: (bool extract, String expression, Array[bool] before, Array[bool] after) -> String
def verify(extract, expression, before, after)
  code = <<~CODE
    class Ticket
      def label
        @title
      end
      def run(flag)
        #{expression}
      end
    end
  CODE
  sig = "class Ticket\n  @title: String?\n  def label: () -> String?\n  def run: (bool) -> bool\nend\n"
  safe = before == after
  proposed = DirectShop.private_title(code, sig, extract, safe ? nil : "may observe the new private method title")
  abort "unexpected result" unless observe(code) == before && observe(proposed) == after
  target, probe = query(code)
  abort "query changed" unless query(proposed) == [target, probe]
  <<~LEAN
    example (own inherited : Methods) (fresh : own "title" = .absent) (free : inherited "title" = .absent) :
        #{safe ? '' : '¬ '}(∀ runtime, answer own inherited #{target} runtime (#{probe}) =
          answer (Receiver.bind own "title" .privateMethod) inherited #{target} runtime (#{probe})) := by
      rw [preserved_iff own inherited "title" #{target} (#{probe}) fresh free]
      decide
  LEAN
end

no = [false, false]
yes = [true, true]
proofs = [false, true].flat_map do |extract|
  [
    verify(extract, "respond_to?(:title)", no, no),
    verify(extract, "respond_to?(:title, nil)", no, no),
    verify(extract, 'respond_to?("title", false)', no, no),
    verify(extract, "respond_to?(:label, true)", yes, yes),
    verify(extract, "respond_to?(:title, true)", no, yes),
    verify(extract, 'respond_to?("ti\x74le", flag)', no, [false, true]),
    verify(extract, 'self.class.private_method_defined?("title")', no, yes),
    verify(extract, "self.class.private_method_defined?(:title, false)", no, yes)
  ]
end
DirectShop.replay("import Receiver\nopen Receiver.Reflection\n" + proofs.join, true)
puts "Preserved eight reflection controls. Refused eight edits visible through private method queries."
