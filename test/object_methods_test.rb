# frozen_string_literal: true

# A method one object has of its own hides the method of its class, and the
# type checker does not say so.
require "test_helper"

class ObjectMethodsTest < Minitest::Test
  include FixtureProject

  RUBY = <<~CODE
    class Card
      def fee = 1
      def early_fee = 2
    end

    class Other
      def size = 2
    end

    module Extra
      def cost = 9
    end

    module Quiet
      def hush = 9
    end
  CODE

  RBS = <<~CODE
    class Card
      def fee: () -> Integer
      def early_fee: () -> Integer
    end
    class Other
      def size: () -> Integer
    end
    module Extra
      def cost: () -> Integer
    end
    module Quiet
      def hush: () -> Integer
    end
    class Desk
      def go: (Card card, Other other, untyped any) -> void
    end
  CODE

  def rename(body: "", extra: "", from: "Card#fee", to: "cost")
    FileUtils.rm_rf(@copy) if @copy
    @copy = Dir.mktmpdir("object")
    %w[lib sig].each { Dir.mkdir(File.join(@copy, _1)) }
    File.write(File.join(@copy, "Steepfile"), original("Steepfile"))
    File.write(File.join(@copy, "lib/card.rb"), "#{RUBY}\n#{extra}\nclass Desk\n  def go(card, other, any)\n    #{body}\n  end\nend\n")
    File.write(File.join(@copy, "sig/card.rbs"), RBS)
    tydy("rename", from, to)
  end

  def assert_refused(reason, **)
    status, rows, = rename(**)
    assert_equal 1, status, rows.inspect
    blocker = kind(rows, "blocker").find { _1["reason"].include?(reason) }
    assert blocker, "#{reason}: #{rows.inspect}"
    assert blocker["fix"]
  end

  def assert_renamed(**)
    status, rows, = rename(**)
    assert_equal 0, status, rows.inspect
    assert_empty kind(rows, "blocker")
    rows
  end

  def test_a_method_given_to_one_object_refuses_the_old_and_the_new_name
    assert_refused("define_singleton_method(:fee) gives one object a fee", body: "any.define_singleton_method(:fee) { 9 }")
    assert_refused("define_singleton_method(\"cost\") gives one object a cost", body: "card.define_singleton_method(\"cost\") { 9 }")
    assert_refused("def any.fee gives one object a fee", body: "def any.fee = 9")
    assert_refused("class << any gives one object a cost", body: "class << any\n      private def cost = 9\n    end")
    assert_refused("class << self gives one object a fee", extra: "class Card\n  def go\n    class << self\n      attr_reader :fee\n    end\n  end\nend")
  end

  def test_a_factory_block_can_override_or_capture_a_method_outside_its_lexical_owner
    assert_refused("Struct.new defines fee", body: "Struct.new(:code) { def fee = 9 }")
    assert_refused("Class.new defines cost", body: "Class.new(Card) { def cost = 9 if true }")
    assert_refused("::Module.new defines fee", extra: "::Module.new { private def fee = 9 }")
    assert_refused("Data.define defines fee", extra: "Data.define(:code) { def fee = 9 }")
    assert_renamed(body: "Struct.new(:code) { def tax = 9 }")
  end

  def test_a_block_that_runs_in_one_object_refuses
    assert_refused("singleton_class.prepend(Extra) gives one object the cost of ::Extra", body: "any.singleton_class.prepend(Extra)")
    assert_refused("any.singleton_class.class_eval gives one object a fee", body: "any.singleton_class.class_eval { def fee = 9 }")
    assert_refused("card.singleton_class.define_method gives one object a cost", body: "card.singleton_class.define_method(:cost) { 9 }")
    assert_refused("any.instance_eval gives one object a fee", body: "any.instance_eval { def fee = 9 }")
    assert_renamed(extra: "Other.singleton_class.class_eval { def cost = 9 }")
  end

  def test_a_new_name_that_only_the_ruby_defines_refuses
    { "attr_reader :cost" => "cost", "alias cost early_fee" => "cost", "define_method(:cost) { 3 }" => "cost",
      "delegate :fresh, to: :items, prefix: true" => "items_fresh", "delegate :fresh, to: :items, prefix: :old" => "old_fresh" }.each do |line, name|
      extra = "class Card\n  #{line}\nend"
      assert_refused("::Card##{name} already exists in Ruby", extra: extra, to: name)
      assert_empty kind(rename(extra: extra.sub("Card", "Other"), to: name)[1], "blocker").select { _1["reason"].include?("already exists") }
    end
    assert_refused("Card.class_eval defines cost in a class", extra: "Card.class_eval { def cost = 3 }")
  end

  def test_an_object_of_another_class_keeps_the_rename
    assert_renamed(body: "other.define_singleton_method(:cost) { 9 }")
    assert_renamed(body: "other.extend(Extra)")
    assert_renamed(extra: "class << Other\n  def cost = 9\nend\ndef Other.cost = 8")
  end

  def test_a_module_that_answers_a_name_refuses_where_it_extends_an_object
    assert_refused("extend(Extra) gives one object the cost of ::Extra", body: "card.extend(Extra)")
    assert_refused("extend(Extra) gives one object the cost of ::Extra", body: "any.extend(Quiet, Extra)")
    assert_renamed(body: "card.extend(Quiet)")
  end

  def test_a_module_the_source_does_not_name_is_an_assumption
    rows = assert_renamed(body: "card.extend(any)")
    assert_equal ["extend(any) gives one object the methods of a module the source does not name"], kind(rows, "assumption").map { _1["reason"] }
  end

  def test_an_alias_of_a_computed_name_refuses_in_a_class_of_the_family
    body = "class Card\n  alias_method :kept, [:early, :fee].join(\"_\").to_sym\nend"
    assert_refused("copies a method whose name is made at run time", extra: body, from: "Card#early_fee")
    assert_renamed(extra: body.sub("class Card", "class Other"), from: "Card#early_fee")
  end

  def test_a_definition_by_a_computed_name_is_an_assumption_where_the_name_fits
    rows = assert_renamed(extra: "class Card\n  define_method(ENV.fetch(\"NAME\")) { 1 }\n  define_method(\"x_\#{1}\") { 1 }\nend")
    assert_equal ["define_method ENV.fetch(\"NAME\") defines a name made at run time"], kind(rows, "assumption").map { _1["reason"] }
  end
end
