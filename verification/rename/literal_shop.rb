# frozen_string_literal: true

# The literal experiment accepts only the two item methods and two cart
# sites in the closed fixture. Reject unmodelled syntax before running it.
module LiteralShop
  module_function

  #: (bool condition) -> void
  def require_shape(condition)
    raise ArgumentError, "outside the literal shop" unless condition
  end

  #: (Prism::DefNode method, Symbol name) -> void
  def check_send(method, name)
    params = method.parameters&.compact_child_nodes
    require_shape(params&.size == 1 && params.first.is_a?(Prism::RequiredParameterNode) && params.first.name == :item)
    call = method.body.body.first
    require_shape(call.is_a?(Prism::CallNode) && call.name == name && call.call_operator == "." &&
                  !call.safe_navigation? && call.receiver.is_a?(Prism::LocalVariableReadNode) &&
                  call.receiver.name == :item && call.arguments.nil? && call.block.nil?)
  end

  #: (String source, Symbol name) -> Array[untyped]
  def bodies(source, name)
    ast = Prism.parse(source)
    require_shape(ast.success?)
    classes = ast.value.statements.body
    require_shape(classes.all? { _1.is_a?(Prism::ClassNode) && _1.constant_path.is_a?(Prism::ConstantReadNode) })
    require_shape(classes.map(&:name) == %i[Item Gift Cart])
    bodies = []
    classes.each do |klass|
      if klass.name == :Gift
        require_shape(klass.superclass.is_a?(Prism::ConstantReadNode) && klass.superclass.name == :Item)
      else
        require_shape(klass.superclass.nil?)
      end
      require_shape(klass.body.is_a?(Prism::StatementsNode))
      methods = klass.body.body
      require_shape(methods.all? { _1.is_a?(Prism::DefNode) && _1.receiver.nil? })
      expected = klass.name == :Cart ? %i[bill quote] : [name]
      require_shape(methods.map(&:name) == expected)
      methods.each do |method|
        require_shape(method.body.is_a?(Prism::StatementsNode) && method.body.body.size == 1)
        if klass.name == :Cart
          check_send(method, name)
        else
          literal = method.body.body.first
          require_shape(method.parameters.nil? && literal.is_a?(Prism::IntegerNode))
          bodies << { owner: klass.name.to_s, name: method.name.to_s, value: literal.value }
        end
      end
    end
    bodies
  end

  # The test compares CRuby's results separately. They are never inputs to Lean.
  #: (String source) -> Array[Integer]
  def run(source)
    shop = Module.new
    shop.module_eval(source)
    cart = shop::Cart.new
    [shop::Item.new, shop::Gift.new].flat_map { |item| [cart.bill(item), cart.quote(item)] }
  end

  #: (String source) -> void
  def reject_unsupported(source)
    changes = {
      "100" => ["", "100; 0", "@x = 1; 100", "raise", "50 + 50", "__method__", "100 rescue 0"],
      "def total" => ["def total(x)", "def total(&b)", "def self.total"],
      "def bill(item)" => ["def bill(item, x = 1)", "def bill(*item)", "def bill(item, &b)"],
      "item.total" => ["item&.total", "item.total(1)", "item.total {}", "item.total; 0", "self.total"],
      "class Item" => ["class Item; include Kernel", "class Item < Object", "puts 0; class Item"]
    }
    changes.each do |from, replacements|
      replacements.each do |replacement|
        bodies(source.sub(from, replacement), :total)
        abort "accepted unsupported syntax replacing #{from} with #{replacement.inspect}"
      rescue ArgumentError => error
        raise unless error.message == "outside the literal shop"
      end
    end
  end
end
