# frozen_string_literal: true

require "open3"
require "rbconfig"
require_relative "test_helper"

# The last def of a class_methods block gives its name to the block. The
# library returns it to the statement that the call is, and nobody reads it.
class ConcernBlockTest < Minitest::Test
  include FixtureProject

  RUBY = "lib/book.rb"
  STAND_IN = File.expand_path("support/concern_stand_in.rb", __dir__)
  REASON = "returns its name, which the enclosing expression may use"

  def test_renames_the_last_def_of_a_block_whose_value_is_dropped
    copy("concern")
    before = sample
    { "Readable::ClassMethods#titled" => "named", "Ordered::ClassMethods#place_after" => "next_place" }.each do |method, name|
      status, rows, = tydy("rename", method, name, "--strict", "--write", fixture: "concern")
      assert_equal 0, status, rows.inspect
      assert_includes file(RUBY), "def #{name}("
    end
    assert_equal "Book: Ruby 1 2", before
    assert_equal before, sample
  end

  # Each of these gives the block's value a reader, or may.
  def test_refuses_where_the_value_may_be_read
    block = "  class_methods do\n    def titled(title)"
    {
      "the call is assigned" => [block, block.sub("class_methods", "NAMED = class_methods")],
      "the call is an argument" => [/^  class_methods do\n    def titled.*?\n  end$/m, "  puts(class_methods do\n    def titled(title) = title\n  end)"],
      "the def is an argument in the block" => ["    def titled(title) = ", "    puts def titled(title) = "],
      "the module is the value of an expression" => [/^module Readable\n.*?^end$/m, "NAMED = module Readable\n  extend ActiveSupport::Concern\n  class_methods do\n    def titled(title) = title\n  end\nend"],
      "the concern writes its own" => ["module Readable\n", "module Readable\n  def self.class_methods(&block) = const_set(:NAMED, super)\n"],
      "a module goes in front of the library's" => [/\A/, "module Keep\n  def class_methods(&block) = const_set(:NAMED, super)\nend\nActiveSupport::Concern.prepend(Keep)\n"],
      "the library's module is opened" => [/\A/, "module ActiveSupport::Concern\n  define_method(:\"class_\" \"methods\") { |&block| const_set(:NAMED, block.call) }\nend\n"],
      "the library's module is opened in its namespace" => [/\A/, "module ActiveSupport\n  module Concern\n    attr_reader :named\n  end\nend\n"],
      "the library's module goes to other code" => [/\A/, "[ActiveSupport::Concern].each { |library| library.prepend(Module.new) }\n"],
      "the library's module is found by its name" => [/\A/, "ActiveSupport.const_get(:Concern).prepend(Module.new)\n"],
      "module_eval keeps the value" => [/\A/, "class Module\n  def module_eval(...) = const_set(:NAMED, super)\nend\n"],
      "module_eval gets another name" => [/\A/, "class Module\n  alias_method :module_eval, :class_eval\nend\n"],
      "a name made at run time" => [/\A/, "%w[class methods].join(\"_\").then { |name| Module.define_method(name) { |&block| const_set(:NAMED, block.call) } }\n"]
    }.each do |label, (from, to)|
      copy("concern")
      ruby = original(RUBY, fixture: "concern").sub(from) { to }
      refute_equal original(RUBY, fixture: "concern"), ruby, label
      File.write(File.join(@copy, RUBY), ruby)
      _, rows, = tydy("rename", "Readable::ClassMethods#titled", "named", fixture: "concern")
      assert kind(rows, "blocker").any? { _1["reason"].include?(REASON) }, "#{label}: #{rows.inspect}"
    end
  end

  def test_refuses_where_the_checker_finds_another_class_methods
    copy("concern")
    sig = original("sig/book.rbs", fixture: "concern").sub("module Readable\n", "module Readable\n  def self.class_methods: () { () -> void } -> untyped\n")
    File.write(File.join(@copy, "sig/book.rbs"), sig)
    _, rows, = tydy("rename", "Readable::ClassMethods#titled", "named", fixture: "concern")
    assert kind(rows, "blocker").any? { _1["reason"].include?(REASON) }, rows.inspect
  end

  private

  def sample
    out, status = Open3.capture2e(RbConfig.ruby, "-r", STAND_IN, "-r", File.join(@copy, RUBY), "-e", "print Book.sample")
    assert status.success?, out
    out
  end
end
