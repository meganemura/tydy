# frozen_string_literal: true

require_relative "test_helper"

# A declaration marked `%a{forwards_to: ::Owner.name}` runs the source and
# nothing else, so a rename of the source renames the forwarder's
# declaration and every call that reaches either, on either receiver or on
# a union of both. Without the mark, or with a mark tydy can show is wrong
# or that something else could answer for, the rename keeps its refusal.
class ForwardsToTest < Minitest::Test
  include FixtureProject

  FIXTURE = "forwards_to"
  SIG = "sig/order.rbs"
  RUBY = "lib/order.rb"
  MARK = "    %a{forwards_to: ::Order.recent}\n"

  def test_inherited_writers_with_escaped_names_or_explicit_self
    edit(SIG) { "module Hooks\nend\n" + _1.sub("class Relation\n", "class Relation\n    include Hooks\n") }
    edit(RUBY) { "module Hooks\nend\n" + _1.sub("class Relation\n", "class Relation\n    include Hooks\n") }
    [
      'define_method(:"new\x65st") { |n| Order::Relation.new(99) }',
      'def other(limit) = Order::Relation.new(99); alias :"new\x65st" other',
      'self.define_method(:newest) { |n| Order::Relation.new(99) }',
      'attr :newest',
      'args = [:attr_reader, :newest]; Hooks.send(*args)',
      'key = :module_eval; Hooks.send(key) { attr_reader :newest }',
      'key = :attr_reader; Hooks.send(key, :newest)',
      'class << self; def install; define_method(:newest) { |n| Order::Relation.new(99) }; end; end; install',
      'class << self; def install; attr_reader :newest; end; end; install',
      'class << self; alias make define_method; end; make(:newest) { |n| Order::Relation.new(99) }',
      'singleton_class.alias_method :make, :define_method; make(:newest) { |n| Order::Relation.new(99) }',
      'h = Hooks; h.define_method(:newest) { |n| Order::Relation.new(99) }',
      'send(:define_method, :newest) { |n| Order::Relation.new(99) }',
      'method(:define_method).call(:newest) { |n| Order::Relation.new(99) }',
      'module_eval("def newest(limit) = Order::Relation.new(99)")',
      'Hooks.public_send(:attr_reader, :newest)',
      'Hooks.__send__(:send, :define_method, :newest) { |n| Order::Relation.new(99) }',
      'Hooks.define_method("new" "est") { |n| Order::Relation.new(99) }',
      'def other(limit) = Order::Relation.new(99); alias_method("new" "est", :other)',
      'attr_reader("new" "est")',
      'define_method("new" + "est") { |n| Order::Relation.new(99) }',
      'name = "new" "est"; define_method(name) { |n| Order::Relation.new(99) }',
      'Hooks.define_method(:newest) { |n| Order::Relation.new(99) }',
      'def other(limit) = self; self.alias_method("new\x65st", :other)',
      'self.attr_reader(:"new\x65st")'
    ].each do |body|
      script("module Hooks; #{body}; end")
      assert_refused("Order.recent", "::Order::Relation#newest already exists in Ruby")
    end
  end

  def test_unrelated_adjacent_literals_on_a_forwarding_ancestor
    edit(SIG) { "module Hooks\nend\n" + _1.sub("class Relation\n", "class Relation\n    include Hooks\n") }
    edit(RUBY) { "module Hooks\nend\n" + _1.sub("class Relation\n", "class Relation\n    include Hooks\n") }
    script('module Hooks; define_method("oth" "er") { |n| self }; class << self; attr_reader :newest; end; end')
    status, rows, = tydy("rename", "Order.recent", "newest", "--strict", "--write", fixture: FIXTURE)
    assert_equal 0, status, rows.inspect
    assert_includes file(RUBY), "relation.newest(5)"
  end

  def test_a_no_argument_installer_can_write_on_an_extended_module
    edit(SIG) { "module Hooks\nend\n" + _1.sub("class Relation\n", "class Relation\n    include Hooks\n") }
    edit(RUBY) { "module Hooks\nend\n" + _1.sub("class Relation\n", "class Relation\n    include Hooks\n") }
    script(<<~RUBY)
      module Factory
        def install
          define_method(:newest) { |n| Order::Relation.new(99) }
        end
      end
      Hooks.extend Factory
      key = :install
      Hooks.send(key)
    RUBY
    assert_refused("Order.recent", "a method writer can run with a forwarding class as self")
  end

  # What runs with another self gives the method to a class that the text
  # around it does not name.
  def test_an_installer_that_is_no_def_or_that_mixes_a_module_in
    edit(SIG) { "module Hooks\nend\n" + _1.sub("class Relation\n", "class Relation\n    include Hooks\n") }
    edit(RUBY) { "module Hooks\nend\n" + _1.sub("class Relation\n", "class Relation\n    include Hooks\n") }
    block = "{ |n| Order::Relation.new(99) }"
    extra = "module Extra\n  def newest(n) = Order::Relation.new(99)\nend\n"
    factory = ->(body) { "module Factory\n  #{body}\nend\nHooks.extend Factory\n" }
    calls = ["Hooks.install", "key = :install\nHooks.send(key)"]
    ["define_method(:install) { define_method(:newest) #{block} }", "define_method(:install) { 1.times { define_method(:newest) #{block} } }", "INSTALL = -> { define_method(:newest) #{block} }\n  define_method(:install, &INSTALL)",
     "def install = include(Extra)", "def install = self.include(Extra)", "def install = send(:include, Extra)", "def install(mod = Extra) = include(mod)", "def install = [Extra].each { include(_1) }",
     "def install = prepend(Extra)", "define_method(:install) { include Extra }", "def install = Extra.send(:append_features, self)", "def install = include(Comparable, Extra)",
     "def install = (m = self; m.include(Extra))"].product(calls).each do |body, call|
      script(extra + factory.(body) + call)
      status, rows, = tydy("rename", "Order.recent", "newest", fixture: FIXTURE)
      assert_equal 1, status, [body, call, kind(rows, "result")].inspect
    end
  end

  # A block at an evaluator gives a module what it holds.
  def test_a_module_that_an_evaluator_fills_is_mixed_in
    edit(SIG) { "module Hooks\nend\n" + _1.sub("class Relation\n", "class Relation\n    include Hooks\n") }
    edit(RUBY) { "module Hooks\nend\n" + _1.sub("class Relation\n", "class Relation\n    include Hooks\n") }
    ["Extra.module_eval { def newest(n) = Order::Relation.new(99) }", "Extra.class_exec(:newest) { |name| define_method(name) { |n| Order::Relation.new(99) } }",
     "Extra.class_eval { alias_method ARGV.first, :to_s }", "FILL = proc { def newest(n) = Order::Relation.new(99) }\nExtra.module_eval(&FILL)", "Extra.module_eval(ARGV.first)"].each do |fill|
      script("module Extra\nend\n#{fill}\nmodule Factory\n  def install = include(Extra)\nend\nHooks.extend Factory\nHooks.install\n")
      status, rows, = tydy("rename", "Order.recent", "newest", fixture: FIXTURE)
      assert_equal 1, status, [fill, kind(rows, "result")].inspect
    end
  end

  # A module that holds neither name, and a loop over a list in the body of
  # a class, give the forwarding class nothing.
  def test_a_mixin_or_a_loop_that_gives_neither_name_passes
    ["module Extra\n  def other = 1\nend\nmodule Factory\n  def install = include(Extra, Comparable)\nend\nArray.class_eval do\n  def shelf_size = size\nend\n",
     "class Shelf\n  %i[open full].each { |name| define_method(name) { 1 } }\n  [1].each { attr_reader :other }\nend\n"].each do |text|
      @copy = nil if @copy && FileUtils.rm_rf(@copy)
      script(text)
      status, rows, = tydy("rename", "Order.recent", "newest", "--write", fixture: FIXTURE)
      assert_equal 0, status, [text, kind(rows, "blocker")].inspect
    end
  end

  # A macro whose string only writes defs, each under a symbol that a caller writes.
  MACRO = <<~'RUBY'
    module Macros
      def titled(name)
        class_eval <<-CODE, __FILE__, __LINE__ + 1
          def #{name}
            long_#{name} || build_#{name}
          end
          def #{name}?
            long_#{name}.to_s != ""
          end
        CODE
      end
    end
    class Page
      extend Macros
      titled(:body)
    end
  RUBY

  SENDER = <<~'RUBY'
    class Shelf
      def self.load(relation, side, size) = [1, 2, 3].public_send(side, size)
      def ends(relation) = Shelf.load(relation, :first, 2) + Shelf.load(relation, :last, 2)
    end
  RUBY

  def test_a_send_by_the_symbols_that_its_callers_write_passes
    shelf(SENDER)
    status, rows, = tydy("rename", "Order.recent", "newest", "--write", fixture: FIXTURE)
    assert_equal 0, status, rows.inspect
  end

  def test_a_send_that_may_take_another_name_is_refused
    {
      "a writer" => SENDER + "Shelf.load(Page, :define_method, :newest)\n",
      "an evaluator" => SENDER + "Shelf.load(Page, :class_eval, \"def newest(limit) = self\")\n",
      "a string, which may change" => SENDER.sub(":last", "\"last\""),
      "a name from data" => SENDER + "Shelf.load(Page, ARGV.first, :newest)\n",
      "a list that is spread" => SENDER + "Shelf.load(*ARGV)\n",
      "a call by the name" => SENDER + "Shelf.public_send(:load, Page, ARGV.first, :newest)\n",
      "a method object" => SENDER + "Shelf.method(:load).call(Page, ARGV.first, :newest)\n",
      "a parameter that is written" => SENDER.sub("= [1, 2, 3].public_send(side, size)", "\n    side = ARGV.first\n    [1, 2, 3].public_send(side, size)\n  end"),
      "a writer that Ruby calls" => SENDER.sub("self.load(relation, side, size)", "self.[]=(relation, side, size)").gsub(/Shelf\.load\(relation, (:\w+), 2\)/, "(Shelf[relation, \\1] = 2)") + "Shelf[Page, :define_method] ||= :newest\n"
    }.each do |what, text|
      @copy = nil if @copy && FileUtils.rm_rf(@copy)
      shelf(text)
      status, rows, = tydy("rename", "Order.recent", "newest", "--write", fixture: FIXTURE)
      assert_equal 1, status, what
      refute_empty kind(rows, "blocker"), what
    end
  end

  def test_a_macro_that_writes_defs_of_other_names_passes
    [MACRO, MACRO.sub("titled(:body)", "titled(:body)\n  titled :other"), "class Page\n  class_eval \"def body = 1\"\nend\n"].each do |text|
      @copy = nil if @copy && FileUtils.rm_rf(@copy)
      script(text)
      status, rows, = tydy("rename", "Order.recent", "newest", "--strict", "--write", fixture: FIXTURE)
      assert_equal 0, status, rows.inspect
      assert_includes file(RUBY), "relation.newest(5)"
    end
  end

  def test_a_macro_that_may_write_the_forwarder_is_refused
    {
      "the new name" => MACRO.sub("titled(:body)", "titled(:newest)"),
      "the old name" => MACRO.sub("titled(:body)", "titled(:recent)"),
      "a name from data" => MACRO.sub("titled(:body)", "titled(ARGV.first)"),
      "a string, which may change" => MACRO.sub("titled(:body)", "titled(\"body\")"),
      "a call by a computed name" => MACRO + "Page.send(ARGV.first, ARGV.last)\n",
      "a module mixed in" => MACRO.sub("CODE\n  end", "  include Extra\n    CODE\n  end"),
      "a def that makes another" => MACRO.sub("build_\#{name}", "self.class.define_method(ARGV.first) { 1 }"),
      "a def that hands a name on" => MACRO.sub("build_\#{name}", "self.class.send(ARGV.first, :newest) { 1 }"),
      "the name in the body alone" => MACRO.sub("def \#{name}\n", "attr_reader :newest\n          def \#{name}\n"),
      "a block" => "module Macros\n  def titled = class_eval { def newest(limit) = self }\nend\n"
    }.each do |what, text|
      @copy = nil if @copy && FileUtils.rm_rf(@copy)
      script(text)
      status, rows, = tydy("rename", "Order.recent", "newest", "--write", fixture: FIXTURE)
      assert_equal 1, status, what
      refute_empty kind(rows, "blocker"), what
    end
  end

  def test_a_selector_alone_supplies_no_name_to_a_method_writer
    edit(RUBY) do |text|
      text.sub("relation.recent(5)", "key = :size; 5.to_s.send(key); relation.recent(5)")
    end
    status, rows, = tydy("rename", "Order.recent", "newest", "--strict", "--write", fixture: FIXTURE)
    assert_equal 0, status, rows.inspect
    assert_includes file(RUBY), "relation.newest(5)"
  end

  def test_an_inherited_ruby_method_can_intercept_forwarding
    edit(SIG) { "class Parent\nend\n" + _1.sub("class Relation", "class Relation < Parent") }
    edit(RUBY) { "class Parent\nend\n" + _1.sub("class Relation", "class Relation < Parent") }
    script("class Parent; private; def newest(limit) = self; end")
    assert_refused("Order.recent", "::Order::Relation#newest already exists in Ruby")
  end

  def test_an_extended_module_can_intercept_the_original_name
    edit(SIG) { _1 + "\nmodule Hooks\nend\nclass Gateway\n  extend Hooks\n#{MARK}    def self.recent: (Integer) -> Order::Relation\nend\n" }
    script("module Hooks; def recent(limit) = self; end; class Gateway; extend Hooks; end")
    assert_refused("Order.recent",
      "::Gateway.recent is marked as forwarding to ::Order.recent, and the project's Ruby writes recent in ::Hooks")
  end

  def test_a_class_can_inherit_a_private_destination_from_module
    edit(SIG) { _1 + "\nclass Gateway\n#{MARK}    def self.recent: (Integer) -> Order::Relation\nend\n" }
    script("class Module; private; def newest(limit) = self; end")
    assert_refused("Order.recent", "::Gateway.newest already exists in Ruby")
  end

  # Active Support writes a class method on a class of CurrentAttributes for
  # each instance method, so no def of the project stands behind it. With no
  # mark the rename says so and stops.
  def test_a_class_method_that_a_library_writes_for_the_instance_method
    marked = "    %a{forwards_to: ::Current#account}\n"
    edit(SIG) { _1 + "\nclass Current\n    def account: () -> String\n#{marked}    def self.account: () -> String\nend\n" }
    edit(RUBY) { _1 + "\nclass Current\n  def account = \"a\"\nend\nputs Current.account\nputs Current.new.account\n" }
    status, rows, = tydy("rename", "Current#account", "owner", "--strict", "--write", fixture: FIXTURE)
    assert_equal 0, status, rows.inspect
    assert_includes file(RUBY), "  def owner = \"a\"\nend\nputs Current.owner\nputs Current.new.owner\n"
    assert_includes file(SIG), "    def owner: () -> String\n    %a{forwards_to: ::Current#owner}\n    def self.owner: () -> String\n"

    assert_refused("Current.owner", "::Current.owner is marked as forwarding to ::Current#owner, which runs in its place")
    edit(SIG) { _1.sub("    %a{forwards_to: ::Current#owner}\n", "") }
    assert_refused("Current#owner", "the RBS declares ::Current.owner and no def in the project makes it, so a library may pass it to the instance method")
  end

  # Active Support writes no class method where the class answers the name.
  def test_a_class_that_answers_the_new_name_itself
    edit(SIG) { _1 + "\nclass Current\n    def account: () -> String\n    %a{forwards_to: ::Current#account}\n    def self.account: () -> String\n    def self.newest: () -> String\nend\n" }
    script("class Current; def account = \"a\"; def self.newest = \"b\"; end\nputs Current.account\n")
    assert_refused("Current#account", "::Current.newest already exists")
  end

  def test_a_computed_send_on_an_unrelated_receiver_stays_separate
    edit(RUBY) do |text|
      text.sub("relation.recent(5)", "key = :newest; 5.public_send(key) rescue nil; relation.recent(5)")
    end
    status, rows, = tydy("rename", "Order.recent", "newest", "--strict", "--write", fixture: FIXTURE)
    assert_equal 0, status, rows.inspect
    assert_includes file(RUBY), "5.public_send(key)"
    assert_includes file(RUBY), "relation.newest(5)"
  end

  def test_a_computed_send_can_reach_the_forwarder_on_the_other_side
    edit(SIG) { _1.sub("relation) -> Order::Relation", "relation) -> Order::Relation?") }
    original = file(RUBY)
    %w[recent newest].each do |key|
      source = original.sub("relation.recent(5)", "key = :#{key}; relation.public_send(key, 5) rescue nil")
      File.write(File.join(@copy, RUBY), source)
      [[], ["--strict"]].each do |flags|
        status, rows, = tydy("rename", "Order.recent", "newest", "--write", *flags, fixture: FIXTURE)
        assert_equal 1, status, rows.inspect
        assert kind(rows, "blocker").any? { _1["reason"] == "public_send names a method at run time" }, rows.inspect
        assert_equal source, file(RUBY)
        assert_includes file(SIG), MARK
      end
    end
  end

  def test_a_computed_constant_does_not_duplicate_the_source_definition
    edit(SIG) { _1.sub("def self.recent", "def recent").sub("::Order.recent", "::Order#recent").sub("singleton(Order)", "Order") }
    edit(RUBY) { _1.sub("def self.recent", "def recent").sub("Order.recent", "Order.new.recent") }
    script("Object.const_set('Short' + 'cut', Order::Relation)")
    status, lines, = tydy("rename", "Order#recent", "newest", "--write", fixture: FIXTURE)
    assert_equal 0, status, lines.inspect
    assert_includes file(RUBY), "def newest(limit)"
  end

  def test_an_empty_splat_can_shift_the_name_of_an_aliased_writer
    script("Object.singleton_class.alias_method(*[], :make, :const_set); Object.make(:Shortcut, Order::Relation); class Shortcut; def newest(limit) = self; end")
    assert_refused("Order.recent", "::Shortcut#newest may be defined on a forwarding class")
  end

  def test_an_alias_can_hide_the_constant_writer
    ["alias install const_set", "alias_method :install, :const_set"].each do |declaration|
      script("class << Object; #{declaration}; end; Object.install(:Shortcut, Order::Relation); class Shortcut; def newest(limit) = self; end")
      assert_refused("Order.recent", "::Shortcut#newest may be defined on a forwarding class")
    end
  end

  def test_a_saved_unbound_writer_can_change_the_forwarder
    %w[instance_method public_instance_method].each do |reader|
      script("writer = Module.#{reader}(:const_set); writer.bind_call(Object, :Shortcut, Order::Relation); class Shortcut; def newest(limit) = self; end")
      assert_refused("Order.recent", "::Shortcut#newest may be defined on a forwarding class")
    end
  end

  def test_the_hint_locates_the_first_possible_computed_writer
    script("op = :method\nwriter = Object.\n  public_send(op, :const_set)\nwriter.call(:Shortcut, Order::Relation)\nclass Shortcut; def newest(limit) = self; end")
    status, rows, = tydy("rename", "Order.recent", "newest", fixture: FIXTURE)
    assert_equal 1, status, rows.inspect
    blocker = kind(rows, "blocker").find { _1["reason"] == "::Shortcut#newest may be defined on a forwarding class" }
    assert_includes blocker.fetch("fix"), "public_send at script/setup.rb:3"
  end

  def test_a_computed_send_can_save_the_constant_writer
    script("op = :method; writer = Object.send(op, :const_set); writer.call(:Shortcut, Order::Relation); class Shortcut; def newest(limit) = self; end")
    assert_refused("Order.recent", "::Shortcut#newest may be defined on a forwarding class")
  end

  def test_a_saved_constant_writer_can_change_the_forwarder
    script("writer = Object.send(:method, :const_set); writer.call(:Shortcut, Order::Relation); class Shortcut; def newest(limit) = self; end")
    assert_refused("Order.recent", "::Shortcut#newest may be defined on a forwarding class")
  end

  def test_a_computed_send_can_set_a_constant
    script("op = :const_set; Object.__send__(op, :Shortcut, Order::Relation); class Shortcut; def newest(limit) = self; end")
    assert_refused("Order.recent", "::Shortcut#newest may be defined on a forwarding class")
  end

  # Every caller of the private method writes the name that the send takes.
  def test_a_parameter_stands_for_the_symbols_its_callers_write
    with = lambda do |call|
      script("class Setup\n  def run = #{call}\n\n  private\n\n  def ask(op, value) = Object.public_send(op, value, Order::Relation)\nend\nclass Shortcut; def newest(limit) = self; end")
    end
    with.("ask(:instance_of?, :Shortcut)")
    _, rows, = tydy("rename", "Order.recent", "newest", fixture: FIXTURE)
    assert_equal ["public_send names a method at run time"], kind(rows, "blocker").map { _1["reason"] }
    ["ask(:const_set, :Shortcut)", "ask(:send, :Shortcut)", "ask(:class_eval, 'Shortcut = Order::Relation')", "ask(gets.to_sym, :Shortcut)"].each do |call|
      with.(call)
      assert_refused("Order.recent", "::Shortcut#newest may be defined on a forwarding class")
    end
  end

  def test_const_set_can_give_the_forwarder_a_second_spelling
    script("Object.const_set(:Shortcut, Order::Relation); class Shortcut; def newest(limit) = self; end")
    assert_refused("Order.recent", "::Shortcut#newest may be defined on a forwarding class")
  end

  def test_the_constant_name_can_be_computed
    script("Object.const_set('Short' + 'cut', Order::Relation); class Shortcut; def recent(limit) = self; end")
    assert_refused("Order.recent", "::Shortcut#recent may be defined on a forwarding class")
  end

  def test_const_set_can_be_called_by_name
    script("Object.public_send(:const_set, 'Shortcut', Order::Relation); class Shortcut; def newest(limit) = self; end")
    assert_refused("Order.recent", "::Shortcut#newest may be defined on a forwarding class")
  end

  def test_const_set_with_an_unrelated_name_does_not_hide_a_forwarded_call
    script("Object.const_set(:Elsewhere, Order::Relation); class Other; def newest(limit) = self; end")
    status, lines, = tydy("rename", "Order.recent", "newest", "--write", fixture: FIXTURE)
    assert_equal 0, status, lines.inspect
  end

  def test_an_alias_can_supply_the_namespace_of_the_superclass
    script(<<~RUBY)
      Shortcut = Order
      class Shortcut
        class Narrow < Relation
        end
      end
      class Order::Narrow
        def newest(limit) = self
      end
    RUBY
    assert_refused("Order.recent", "::Shortcut::Narrow may inherit from a forwarding class through ::Shortcut::Relation")
  end

  def test_a_qualified_assignment_can_hide_the_original_name
    script("class Box; end; Box::Shortcut = Order::Relation; class Box::Shortcut; def recent(limit) = self; end")
    assert_refused("Order.recent", "::Box::Shortcut#recent may be defined on a forwarding class")
  end

  def test_a_subclass_can_inherit_through_an_alias
    script("Shortcut = Order::Relation; class Short < Shortcut; def newest(limit) = self; end")
    assert_refused("Order.recent", "::Short may inherit from a forwarding class through ::Shortcut")
  end

  def test_an_assignment_without_a_matching_definition_does_not_block
    script("Shortcut = Order::Relation; class Shortcut; def unrelated = self; end")
    status, lines, = tydy("rename", "Order.recent", "newest", "--write", fixture: FIXTURE)
    assert_equal 0, status, lines.inspect
  end

  def test_reopened_under_a_constant_alias
    script("Shortcut = Order::Relation; class Shortcut; def newest(limit) = self; end")
    assert_refused("Order.recent", "::Shortcut#newest may be defined on a forwarding class")
  end

  def test_a_forwarder_can_have_a_destination_only_in_ruby
    script("class Order::Relation; def newest(limit) = self; end")
    assert_refused("Order.recent", "::Order::Relation#newest already exists in Ruby")
  end

  def test_a_subclass_can_hide_the_destination_outside_the_checked_files
    edit(SIG) { _1 + "\nclass Order::Narrow < Order::Relation\nend\n" }
    script("class Order::Narrow < Order::Relation; def newest(limit) = self; end")
    assert_refused("Order.recent", "::Order::Narrow#newest already exists in Ruby")
  end

  def test_a_subclass_can_override_the_forwarder_only_in_ruby
    edit(SIG) { _1 + "\nclass Order::Narrow < Order::Relation\nend\n" }
    script("class Order::Narrow < Order::Relation; def recent(limit) = self; end")
    assert_refused("Order.recent",
      "::Order::Relation#recent is marked as forwarding to ::Order.recent, and the project's Ruby writes recent in ::Order::Narrow")
  end

  def test_the_signature_can_omit_the_subclass
    script("class Order::Narrow < Order::Relation; def newest(limit) = self; end")
    assert_refused("Order.recent", "::Order::Narrow may inherit from ::Order::Relation but is missing from its RBS descendants")
  end

  def test_parentheses_can_hide_the_forwarding_parent
    script("class Order::Narrow < ((Order::Relation)); def newest(limit) = self; end")
    assert_refused("Order.recent", "::Order::Narrow may inherit from ::Order::Relation but is missing from its RBS descendants")
  end

  def test_the_same_name_in_an_unrelated_class_is_safe
    script("class Other; def newest(limit) = self; end")
    status, lines, = tydy("rename", "Order.recent", "newest", "--write", fixture: FIXTURE)
    assert_equal 0, status, lines.inspect
  end

  def test_the_source_and_its_forwarder_are_renamed_as_one_method
    status, lines, = tydy("rename", "Order.recent", "newest", "--write", fixture: FIXTURE)
    assert_equal 0, status, lines.inspect
    ruby = file(RUBY)
    assert_includes ruby, "def self.newest(limit)"
    assert_includes ruby, "relation.newest(5)"
    assert_includes ruby, "source.newest(3)"
    assert_includes ruby, "Order.newest(1)"
    refute_includes ruby, "recent"
    sig = file(SIG)
    assert_includes sig, "def self.newest: (Integer limit)"
    assert_includes sig, "%a{forwards_to: ::Order.newest}\n    def newest: (Integer limit)"
    status, lines, = tydy("rename", "Order.newest", "recent", "--write", fixture: FIXTURE)
    assert_equal 0, status, lines.inspect
    assert_equal original(SIG, fixture: FIXTURE), file(SIG)
    assert_equal original(RUBY, fixture: FIXTURE), file(RUBY)
  end

  def test_only_the_source_name_changes_in_an_inline_mark
    mark = "    %a{note: café recent} %a[forwards_to: Order.recent  ] "
    edit(SIG) { _1.sub(MARK + "    ", mark) }
    status, lines, = tydy("rename", "Order.recent", "newest", "--write", fixture: FIXTURE)
    assert_equal 0, status, lines.inspect
    assert_includes file(SIG), "%a{note: café recent} %a[forwards_to: Order.newest  ] def newest:"
  end

  def test_without_the_mark_a_call_on_both_receivers_is_refused
    edit(SIG) { _1.sub(MARK, "") }
    assert_refused("Order.recent", "the call reaches ::Order.recent and also ::Order::Relation#recent")
  end

  def test_the_forwarder_is_renamed_through_its_source
    assert_refused("Order::Relation#recent", "::Order::Relation#recent is marked as forwarding to ::Order.recent, which runs in its place")
  end

  def test_a_def_in_the_forwarders_class_is_refused
    edit(RUBY) { _1.sub("      @limit = limit\n    end\n", "      @limit = limit\n    end\n\n    def recent(limit)\n      self\n    end\n") }
    assert_refused("Order.recent",
      "::Order::Relation#recent is marked as forwarding to ::Order.recent, and the project's Ruby writes recent in ::Order::Relation")
  end

def test_an_unmarked_override_of_the_forwarder_is_refused
  edit(SIG) { _1 + "\nclass Order::Narrow < Order::Relation\n  def recent: (Integer limit) -> Order::Relation\nend\n" }
  edit(RUBY) { _1 + "\nclass Order::Narrow < Order::Relation\n  def recent(limit)\n    self\n  end\nend\n" }
  assert_refused("Order.recent",
    "::Order::Relation#recent is marked as forwarding to ::Order.recent, and ::Order::Narrow#recent is one method with it as well")
end

def test_a_marked_override_of_the_forwarder_is_renamed_with_it
  edit(SIG) { _1 + "\nclass Order::Narrow < Order::Relation\n  %a{forwards_to: ::Order.recent}\n  def recent: (Integer limit) -> Order::Relation\nend\n" }
  edit(RUBY) { _1 + "\nclass Order::Narrow < Order::Relation\nend\n" }
  status, lines, = tydy("rename", "Order.recent", "newest", "--write", fixture: FIXTURE)
  assert_equal 0, status, lines.inspect
  assert_equal 0, file(SIG).scan("def recent").size, file(SIG)
  assert_equal 2, file(SIG).scan("forwards_to: ::Order.newest").size
end

  def test_a_mark_with_another_name_is_refused
    edit(SIG) { _1.sub("::Order.recent}", "::Order.recent}\n    def latest: () -> void\n    %a{forwards_to: ::Order.recent}") }
    assert_refused("Order.recent", "::Order::Relation#latest forwards to ::Order.recent, which has another name")
  end

  def test_a_second_mark_is_refused
    edit(SIG) { _1.sub(MARK, MARK + MARK) }
    assert_refused("Order.recent", "::Order::Relation#recent has more than one forwards_to annotation")
  end

  def test_a_forwarder_that_already_answers_the_new_name_is_refused
    edit(SIG) { _1.sub("    def initialize: (Integer limit) -> void\n", "    def initialize: (Integer limit) -> void\n    def newest: () -> void\n") }
    edit(RUBY) { _1.sub("      @limit = limit\n    end\n", "      @limit = limit\n    end\n\n    def newest\n    end\n") }
    assert_refused("Order.recent", "::Order::Relation#newest already exists")
  end

  private

  # A file that the checker reads, with the class Shelf in the signatures.
  def shelf(text)
    root = copy(FIXTURE)
    File.write(File.join(root, "lib/shelf.rb"), text)
    File.write(File.join(root, "sig/shelf.rbs"), "class Shelf\n  def self.load: (untyped, Symbol, Integer) -> untyped\n  def ends: (untyped) -> untyped\nend\n")
  end

  def script(text)
    root = copy(FIXTURE)
    FileUtils.mkdir_p(File.join(root, "script"))
    File.write(File.join(root, "script/setup.rb"), text + "\n")
  end

  def edit(path)
    copy(FIXTURE)
    full = File.join(@copy, path)
    File.write(full, yield(File.read(full)))
  end

  def assert_refused(method, reason)
    copy(FIXTURE)
    before = [file(RUBY), file(SIG)]
    status, lines, = tydy("rename", method, "newest", "--write", fixture: FIXTURE)
    assert_equal 1, status, lines.inspect
    assert_includes kind(lines, "blocker").map { _1["reason"] }, reason
    assert_equal before, [file(RUBY), file(SIG)]
  end
end
