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
      "a name made at run time" => [/\A/, "%w[class methods].join(\"_\").then { |name| Module.define_method(name) { |&block| const_set(:NAMED, block.call) } }\n"],
      "a send defines module_eval" => [/\A/, %(KIND = "module"\nNAMED = []\nModule.send(:define_method, "\#{KIND}_eval") { |&b| class_exec(&b).tap { |n| NAMED << n } }\n)],
      "a public send defines module_eval" => [/\A/, %(KIND = "module"\nNAMED = []\nModule.public_send(:define_method, "\#{KIND}_eval") { |&b| class_exec(&b).tap { |n| NAMED << n } }\n)],
      "a handle on the definer" => [/\A/, %(KIND = "module"\nNAMED = []\nModule.method(:define_method).call("\#{KIND}_eval") { |&b| class_exec(&b).tap { |n| NAMED << n } }\n)],
      "a send of the definer's name made at run time" => [/\A/, %(KIND = "module"\nNAMED = []\nModule.send(%w[define method].join("_"), "\#{KIND}_eval") { |&b| class_exec(&b).tap { |n| NAMED << n } }\n)],
      "a send gives another method the name" => [/\A/, %(KIND = "module"\nNAMED = []\nclass Module\n  def keeps(&b) = class_exec(&b).tap { |n| NAMED << n }\n  send(:alias_method, "\#{KIND}_eval", :keeps)\nend\n)],
      "an alias with a name made at run time" => [/\A/, %(KIND = "module"\nNAMED = []\nclass Module\n  def keeps(&b) = class_exec(&b).tap { |n| NAMED << n }\n  alias :"\#{KIND}_eval" keeps\nend\n)],
      "a fold runs the definer" => [/\A/, %(KIND = "module"\nNAMED = []\nclass Module\n  def keeps(&b) = class_exec(&b).tap { |n| NAMED << n }\nend\n[[Module, "\#{KIND}_eval", :keeps]].each(&:alias_method)\n)],
      "the concern takes the method from a module" => [/\A(.*?module Readable\n)/m, %(KIND = "class"\nNAMED = []\nmodule Keep\n  send(:define_method, "\#{KIND}_methods") { |&b| NAMED << super(&b); NAMED.last }\nend\nmodule Readable\n  extend Keep\n)],
      "a delegate with a prefix" => [/\A/, %(class Module\n  delegate :eval, to: :keeper, prefix: :module\nend\n)],
      "code with the name in parts" => [/\A/, %(KIND = "module"\nNAMED = []\nModule.class_eval("def \#{KIND}_eval(&b); class_exec(&b).tap { |n| NAMED << n }; end")\n)],
      "code from a method" => [/\A/, %(NAMED = []\ndef code(kind) = "def \#{kind}_eval(&b); class_exec(&b).tap { |n| NAMED << n }; end"\nModule.class_eval(code("module"))\n)],
      "code of a parameter that a call gives the name" => [/\A/, %(NAMED = []\ndef keep(name) = Module.class_eval("def \#{name}_eval(&b); class_exec(&b).tap { |n| NAMED << n }; end")\nkeep(:module)\n)],
      "code of a parameter that a string may fill" => [/\A/, %(NAMED = []\ndef keep(name) = Module.class_eval("def \#{name}(&b); class_exec(&b).tap { |n| NAMED << n }; end")\nkeep(%w[module eval].join("_"))\n)],
      "code of a parameter that a send fills" => [/\A/, %(NAMED = []\ndef keep(name) = Module.class_eval("def \#{name}(&b); class_exec(&b).tap { |n| NAMED << n }; end")\nkeep(:fine)\nsend(:keep, %w[module eval].join("_"))\n)],
      "a trace sees what returns" => [/\A/, "NAMED = []\nTracePoint.new(:return) { |t| NAMED << t.return_value if t.return_value.is_a?(Symbol) }.enable\n"]
    }.each do |label, (from, to)|
      copy("concern")
      ruby = original(RUBY, fixture: "concern").sub(from) { to }
      refute_equal original(RUBY, fixture: "concern"), ruby, label
      File.write(File.join(@copy, RUBY), ruby)
      _, rows, = tydy("rename", "Readable::ClassMethods#titled", "named", fixture: "concern")
      assert kind(rows, "blocker").any? { _1["reason"].include?(REASON) }, "#{label}: #{rows.inspect}"
    end
  end

  # `load` runs a file of any name.
  def test_refuses_where_another_file_replaces_the_method
    %w[lib/keep lib/keep.txt].each do |path|
      copy("concern")
      ruby = original(RUBY, fixture: "concern")
      File.write(File.join(@copy, RUBY), "load File.join(__dir__, #{File.basename(path).inspect})\n#{ruby}")
      File.write(File.join(@copy, path), "NAMED = []\nclass Module\n  def module_eval(&b) = class_exec(&b).tap { |n| NAMED << n }\nend\n")
      _, rows, = tydy("rename", "Readable::ClassMethods#titled", "named", fixture: "concern")
      assert kind(rows, "blocker").any? { _1["reason"].include?(REASON) }, "#{path}: #{rows.inspect}"
    end
  end

  # Code of these kinds stands in real apps, and shows that it gives neither
  # method another body.
  def test_renames_beside_code_that_shows_its_names
    copy("concern")
    macro = <<~'RUBY'
      module Marked
        def marked(name, strict: false)
          class_eval <<-CODE, __FILE__, __LINE__ + 1
            def #{name}? = @#{name} == true
          CODE
          define_method(:"#{name}!") { instance_variable_set(:"@#{name}", true) }
        end
      end

      class Shelf
        extend Marked
        marked :full
        marked :open, strict: true
        def pick(side, size) = [1, 2, 3].public_send(side, size)
        def ends = pick(:first, 1) + pick(:last, 1)
        def each_end(&block) = ends.each(&block)
        def ask(name) = public_send(name)
      end
    RUBY
    File.write(File.join(@copy, RUBY), macro + original(RUBY, fixture: "concern"))
    File.write(File.join(@copy, "notes.md"), "# The module Concern\n\n- `module_eval` runs `class_methods` (see eval).\n")
    File.write(File.join(@copy, "scan.ignore"), %({ "code": "class_eval(\\"def name\\")", "module": "Concern", "send": ["module_eval"] }\n))
    status, rows, = tydy("rename", "Readable::ClassMethods#titled", "named", "--write", fixture: "concern")
    assert_equal 0, status, rows.inspect
    assert_includes file(RUBY), "def named("
    assert_equal "Book: Ruby 1 2", sample
  end

  # Ruby runs a writer, an operator, and a hook from places that are no call
  # of the name, so the calls in the texts do not show what they pass.
  def test_refuses_a_name_that_ruby_passes_to_a_method_by_itself
    head = "module Watch; end\nModule.prepend(Watch)\nclass Kind\n  def self.%s\n    Watch.class_eval(\"def \#{kind}_eval(*) = super\")\n  end\n  def self.kind = nil\nend\n"
    assert_empty reasons(format(head, "make(kind)") + "Kind.make(:extra)\n")
    { "kind=(kind)" => ["Kind.kind = :extra\nKind.kind, OTHER = :module, 1\n", "Kind.kind = :extra\nKind.kind ||= :module\n", "Kind.kind = :extra\nfor Kind.kind in [:module] do end\n", "Kind.kind = :extra\nbegin; raise \"module\"; rescue => Kind.kind; end\n"],
      "[]=(kind, x)" => ["Kind[:extra] = 1\nKind[:module] ||= 1\n"],
      "===(kind)" => ["Kind === :extra\ncase :module when Kind then 1 end\n", "Kind === :extra\n[:module].grep(Kind)\n"],
      "singleton_method_added(kind)" => ["Kind.singleton_method_added(:extra)\ndef Kind.module = 1\n"] }.each do |name, uses|
      uses.each { |use| refute_empty reasons(format(head, name) + use), use }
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

  # The refusals where the project also holds the code.
  def reasons(code)
    copy("concern")
    File.write(File.join(@copy, RUBY), code + original(RUBY, fixture: "concern"))
    _, rows, = tydy("rename", "Readable::ClassMethods#titled", "named", fixture: "concern")
    kind(rows, "blocker").map { _1["reason"] }
  end

  def sample
    out, status = Open3.capture2e(RbConfig.ruby, "-r", STAND_IN, "-r", File.join(@copy, RUBY), "-e", "print Book.sample")
    assert status.success?, out
    out
  end
end
