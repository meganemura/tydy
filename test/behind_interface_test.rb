# frozen_string_literal: true

require_relative "test_helper"

# A rename of an interface's method renames it in every class that the RBS
# gives all the interface's methods, at the calls through the interface, and
# in the interface.
class BehindInterfaceTest < Minitest::Test
  include FixtureProject

  FIXTURE = "behind_interface"
  SIG = "sig/desk.rbs"
  RUBY = "lib/desk.rb"

  def test_every_class_behind_the_interface_is_renamed
    status, lines, = tydy("rename", "_Paper#total", "amount", "--write", fixture: FIXTURE)
    assert_equal 0, status, lines.inspect
    result = lines.last["result"]
    assert_equal ["checked", ["::Order#total", "::Refund#total"]], result.values_at("proof", "family")
    assert_includes lines.filter_map { _1.dig("assumption", "reason") }.join, "every value typed ::_Paper is taken to be of ::Order or ::Refund"
    assert_equal 2, file(RUBY).scan("paper.amount").size + file(RUBY).scan("paper&.amount").size
    assert_includes file(RUBY), "shelf.total"
    assert_includes file(SIG), "interface _Paper\n  def receipt: () -> String\n  def amount: () -> Integer"
    assert_includes file(SIG), "class Shelf\n  def total: () -> Integer"
  end

  def test_the_class_alone_points_to_a_read_only_check_of_the_interface
    status, lines, = tydy("rename", "Order#total", "amount", fixture: FIXTURE)
    assert_equal 1, status
    hint = lines.filter_map { _1.dig("blocker", "fix") }.find { _1.include?("tydy refs ::_Paper#total") }
    assert_includes hint, "assumptions"
    status, rows, = tydy("refs", "_Paper#total", fixture: FIXTURE)
    assert_equal 0, status, rows.inspect
    assert_equal ["::Order#total", "::Refund#total"], rows.last.dig("result", "family")
    refute_empty kind(rows, "assumption")
  end

  # Only Order has a total, so a rename of the class's method changes what one
  # of the interface's method changes.
  def test_a_class_that_alone_fits_is_renamed_by_its_own_name
    only_order
    status, lines, = tydy("rename", "Order#total", "amount", "--write", fixture: FIXTURE)
    assert_equal 0, status, lines.inspect
    assert_equal ["::Order#total", "checked", ["::Order#total"]], lines.last["result"].values_at("method", "proof", "family")
    assert_includes lines.filter_map { _1.dig("assumption", "reason") }.join, "every value typed ::_Paper is taken to be of ::Order, since"
    assert_includes file(RUBY), "paper.amount"
    assert_includes file(RUBY), "paper&.amount"
    assert_includes file(SIG), "interface _Paper\n  def receipt: () -> String\n  def amount: () -> Integer"
    assert_equal "order: 3", printed(3)
  end

  def test_a_class_that_alone_fits_makes_the_plan_of_the_interface
    only_order
    named, sole = %w[_Paper#total Order#total].map { tydy("refs", _1, fixture: FIXTURE)[1].filter_map { |l| l["reference"] || l["assumption"] } }
    assert_equal named, sole
    refute_empty sole
  end

  # A generator writes what a record answers in an interface that the class
  # includes.
  def test_a_class_that_fits_by_an_interface_it_includes
    edit(SIG) { _1.sub("class Refund\n  def total: () -> Integer\n  def receipt: () -> String\n", "interface _Row\n  def total: () -> Integer\n  def receipt: () -> String\nend\n\nclass Refund\n  include _Row\n") }
    _, lines, = tydy("refs", "_Paper#total", fixture: FIXTURE)
    assert_equal ["::Order#total", "::Refund#total"], lines.last.dig("result", "family"), lines.inspect
    assert_refused("the call goes through the interface ::_Paper#total", "Order#total")
  end

  def test_a_class_that_alone_fits_is_refused_with_strict
    only_order
    assert_equal 1, tydy("rename", "Order#total", "amount", "--strict", fixture: FIXTURE)[0]
  end

  def test_a_class_that_alone_fits_is_refused_beside_one_the_rbs_does_not_know
    only_order
    edit(RUBY) { _1 + "\nclass Draft\n  def receipt = \"draft\"\n  def total = 0\nend\n" }
    assert_refused("the call goes through the interface ::_Paper#total", "Order#total")
  end

  # The body may ask for the total alone, and then untyped code may pass an
  # object of any class that has one.
  def test_a_class_that_alone_fits_is_refused_beside_another_class_with_the_name
    hint = "the call goes through the interface ::_Paper#total"
    [["class Shelf\n", "class Shelf\n  def total: () -> Integer\n", "class Shelf\n  def total = 1\n"], ["class Shelf\n", "class Shelf\n  def self.total: () -> Integer\n", "class Shelf\n  def self.total = 1\n"],
     ["class Shelf\n", "class Shelf\n  def method_missing: (*untyped) -> untyped\n", "class Shelf\n  def method_missing(*) = 1\n"], ["class Shelf\n", "class Shelf\n", "class Shelf\n  def method_missing(*) = 1\n"],
     ["class Shelf\n", "class Shelf\n", "class Shelf\n  define_method(:total) { 1 }\n"], ["class Shelf\n", "class Shelf\n  attr_reader total: Integer\n", "class Shelf\n  attr_reader :total\n"]].each do |at, sig, ruby|
      @copy = nil
      only_order
      edit(SIG) { _1.sub(at, sig) }
      edit(RUBY) { _1.sub(at, ruby) }
      assert_refused(hint, "Order#total")
    end
  end

  # A class can get the method in a way that no def shows.
  def test_a_class_that_alone_fits_is_refused_beside_one_that_is_given_the_method
    hint = "the call goes through the interface ::_Paper#total"
    ["Row = Struct.new(:total)\n", "class Row < Struct.new(:total); end\n", "Row = Data.define(:total)\n", "require \"ostruct\"\ndef row = OpenStruct.new(total: 1)\n", "require \"ostruct\"\ndef row(held) = ::OpenStruct.new(held)\n",
     "require \"delegate\"\nclass Row < SimpleDelegator\nend\n", "require \"delegate\"\nclass Row < DelegateClass(Order)\nend\n", "require \"forwardable\"\nclass Row\n  extend Forwardable\n  def_delegator :@held, :sum, :total\nend\n",
     "require \"forwardable\"\nclass Row\n  extend Forwardable\n  def_delegators :@held, :total\nend\n", "class Row\n  class_eval \"def total = 1\"\nend\n", "class Row\n  NAMES = %w[total sum]\n  NAMES.each { |name| define_method(name) { 1 } }\nend\n",
     "class Row\n  def self.make(name) = define_method(name) { 1 }\n  make(gets)\nend\n", "class Row\n  def sum = 1\n  alias total sum\nend\n", "class Row\n  def sum = 1\n  alias_method :total, :sum\nend\n", "Row = Class.new\nRow.define_method(:total) { 1 }\n",
     "ROW = Class.new { def total = 1 }\n", "module Totals\n  def total = 1\nend\n", "class Row\n  delegate_missing_to :held\nend\n", "class Row\n  define_method(:method_missing) { |*| 1 }\nend\n", "class Order\n  class Row\n    def total = 1\n  end\nend\n"].each do |code|
      @copy = nil
      only_order
      edit(RUBY) { _1 + "\n" + code }
      assert_refused(hint, "Order#total")
    end
  end

  # One object can get the method, and a name can come from anywhere.
  def test_a_class_that_alone_fits_is_refused_beside_an_object_that_is_given_the_method
    ["row = Shelf.new\nrow.define_singleton_method(:total) { 1 }\n", "row = Shelf.new\nrow.define_singleton_method(ENV.fetch(\"X\", \"to\" + \"tal\")) { 1 }\n", "def make(*names) = Struct.new(*names)\nmake(:total)\n",
     "row = JSON.parse('{\"total\": 1}')\nStruct.new(*row.keys.map(&:to_sym))\n", "S = Struct\nS.new(:sum)\n", "Struct.method(:new).call(:sum)\n", "class Made < Struct\nend\n", "Object.const_get(\"Struct\").new(gets.to_sym)\n",
     "class Row\n  def self.method_missing(name) = 1\nend\n", "class Row\n  class << self\n    def method_missing(name) = 1\n  end\nend\n", "row = Shelf.new\nclass << row\n  def method_missing(name) = 1\nend\n", "def (Shelf.new).method_missing(name) = 1\n",
     "class Order\n  def self.method_missing(name) = 1\nend\n", "Shelf.new.define_singleton_method(:method_missing) { |name| 1 }\n", "Shelf.new.public_send(:define_singleton_method, gets) { 1 }\n", "Shelf.select(\"1 AS total\")\n", "Shelf.select(\"1 \#{gets} total\")\n",
     "Struct.new(:sum, *gets.split)\n", "Struct.new(:sum, &gets)\n", "ActiveSupport::OrderedOptions.new\n", "def test(name) = Struct\ntest \"total\"\n", "case gets\nwhen \"total\" then 1\nend\n"].each do |code|
      @copy = nil
      only_order
      edit(RUBY) { _1 + "\n" + code }
      assert_refused("the call goes through the interface ::_Paper#total", "Order#total")
    end
  end

  # A block around a line, or a send, may give another class the name.
  def test_a_class_that_alone_fits_is_refused_beside_a_maker_that_runs_elsewhere
    ["class Order\n  Shelf.class_eval { attr_accessor(\"to\" + \"tal\") }\nend\n", "class Order\n  Row = Class.new { attr_accessor(\"to\" + \"tal\") }\nend\n", "class Order\n  class << self\n    attr_accessor :total\n  end\nend\n",
     "class Order\n  def self.total = 1\nend\n", "class Order\n  class << self\n    def total = 1\n  end\nend\n", "[:attr_accessor].each { |m| Shelf.public_send(m, \"to\" + \"tal\") }\n",
     "[\"to\" + \"tal\"].inject(Shelf, :attr_accessor)\n"].each do |code|
      @copy = nil
      only_order
      edit(RUBY) { _1 + "\n" + code }
      assert_refused("the call goes through the interface ::_Paper#total", "Order#total")
    end
  end

  # Nothing in the text says that such a call makes a method.
  def test_a_class_that_alone_fits_assumes_that_a_hidden_send_gives_no_method
    { "Shelf.public_send(*gets.split)\n" => true, "[Shelf, \"to\" + \"tal\"].inject(gets.to_sym)\n" => true, "Shelf.public_send(gets, gets)\n" => true,
      "Shelf.public_send(gets, 1)\n" => false, "%i[pred succ].each { |m| 1.public_send(m, gets) }\n" => false, "gets.to_s.chars.reduce(gets) { |a, b| a + b }\n" => false }.each do |code, assumed|
      @copy = nil
      only_order
      edit(RUBY) { _1 + "\nif ARGV.any?\n" + code + "end\n" }
      status, lines, = tydy("rename", "Order#total", "amount", fixture: FIXTURE)
      assert_equal 0, status, [code, lines].inspect
      assert_equal assumed, lines.any? { _1.dig("assumption", "reason").to_s.start_with?("the text shows neither") }, [code, lines].inspect
    end
  end

  def test_a_class_that_alone_fits_is_refused_beside_its_own_class_method
    only_order
    edit(SIG) { _1.sub("class Order\n", "class Order\n  def self.total: () -> Integer\n") }
    assert_refused("the call goes through the interface ::_Paper#total", "Order#total")
  end

  # `load` takes a file of any name.
  def test_a_class_that_alone_fits_is_refused_beside_a_file_that_load_may_run
    lines = ["load File.join(__dir__, \"../script/x\")", "send(:load, File.join(__dir__, \"../script/x\"))", "[File.join(__dir__, \"../script/x\")].each(&method(:load))"]
    { "class Extra\n  def total = 1\nend\n" => false, "class Extra\n  define_method(gets) { 1 }\nend\n" => false, "The total: 1 (see below\n" => true, "class Extra\n  def sum = 1\nend\n" => true }.to_a.product(lines).each do |(text, renamed), line|
      @copy = nil
      only_order
      edit(RUBY) { _1 + "\n#{line} if ARGV.any?\n" }
      FileUtils.mkdir_p(File.join(@copy, "script"))
      File.write(File.join(@copy, "script/x"), text)
      next assert_refused("the call goes through the interface ::_Paper#total", "Order#total") unless renamed
      assert_equal 0, tydy("rename", "Order#total", "amount", fixture: FIXTURE)[0], text
    end
  end

  def test_a_class_that_alone_fits_is_renamed_beside_what_gives_no_object_the_method
    ["Row = Struct.new(:sum, :size, keyword_init: true)\n", "row = Shelf.new\nrow.define_singleton_method(:sum) { 1 }\n", "test \"the total of an order\" do\nend\n", "load Gem.bin_path(\"rake\", \"rake\") if ARGV.any?\n", "puts [1, 2].inject(0) { |a, b| a + b }, [1, 2].inject(:+), 1.public_send(:+, 2), 1.public_send(%i[pred succ].sample)\n"].each do |code|
      @copy = nil
      only_order
      edit(RUBY) { _1 + "\n" + code }
      status, lines, = tydy("rename", "Order#total", "amount", fixture: FIXTURE)
      assert_equal 0, status, [code, lines].inspect
    end
  end

  def test_a_class_that_alone_fits_is_renamed_beside_a_list_of_other_names
    list = "class Row\n  NAMES = %i[sum size]\n  attr_reader(*NAMES)\nend\n"
    { list => true, "#{list}ALL = [:due] + Row::NAMES\n" => true, "#{list}ALL = (Row::NAMES | []).size\n" => true, "#{list}Row::NAMES << :total\n" => false, "#{list}keep(Row::NAMES)\n" => false,
      "#{list}class Bag\n  def +(list) = list << :total\nend\nBag.new + Row::NAMES\n" => false }.each do |code, renamed|
      @copy = nil
      only_order
      edit(RUBY) { _1 + "\n" + code }
      next assert_refused("the call goes through the interface ::_Paper#total", "Order#total") unless renamed
      assert_equal 0, tydy("rename", "Order#total", "amount", fixture: FIXTURE)[0], code
    end
  end

  # A plan on top of a rename hides or moves the method, and the interface
  # would ask for it still.
  def test_another_change_of_a_class_that_alone_fits_is_refused
    only_order
    [%w[private Order#total], %w[delete Order#total], %w[rename _Paper#missing amount]].each do |args|
      status, lines, = tydy(*args, fixture: FIXTURE)
      assert_equal 1, status, [args, lines].inspect
    end
  end

  def test_a_class_that_alone_fits_two_interfaces_is_renamed_in_both
    only_order
    slip
    status, lines, = tydy("rename", "Order#total", "amount", "--write", fixture: FIXTURE)
    assert_equal 0, status, lines.inspect
    assert_includes file(SIG), "interface _Slip\n  def stamp: () -> String\n  def amount: () -> Integer"
    assert_includes file(RUBY), "def slip(slip) = slip.amount"
  end

  # Each of the interfaces counts, and not the one that the caller named alone.
  def test_a_class_whose_fit_to_another_interface_the_rbs_does_not_declare_is_refused
    slip
    edit(SIG) { _1.sub("class Refund\n", "class Refund\n  def stamp: () -> String\n") }
    edit(RUBY) { _1.sub("class Refund\n", "class Refund\n  def stamp = \"\"\n\n") }
    assert_equal 0, tydy("rename", "_Paper#total", "amount", fixture: FIXTURE)[0]
    edit(RUBY) { _1.sub("class Shelf\n", "class Shelf\n  def stamp = \"\"\n\n") }
    assert_refused("::Shelf has stamp, which the RBS does not declare, so it may stand behind ::_Slip")
  end

  def test_a_class_that_fits_beside_a_librarys_is_refused
    edit(SIG) { _1.sub("class Order\n", "interface _Sized\n  def size: () -> Integer\nend\n\nclass Order\n  def size: () -> Integer\n").sub("class Printer\n", "class Printer\n  def long: (_Sized sized) -> Integer\n") }
    edit(RUBY) { _1.sub("class Order\n", "class Order\n  def size = 1\n\n").sub("class Printer\n", "class Printer\n  def long(sized) = sized.size\n\n") }
    assert_refused("the call goes through the interface ::_Sized#size", "Order#size")
  end

  def test_a_class_method_beside_an_interface_is_refused
    only_order
    edit(SIG) { _1 + "\nmodule Blank\n  def self.receipt: () -> String\n  def self.total: () -> Integer\nend\n" }
    edit(RUBY) { _1 + "\nmodule Blank\n  def self.receipt = \"\"\n  def self.total = 0\nend\n" }
    assert_refused("the call goes through the interface ::_Paper#total", "Order#total")
    assert_refused("the call goes through the interface ::_Paper#total", "Blank.total")
  end

  def test_strict_refuses_the_assumption
    status, lines, = tydy("rename", "_Paper#total", "amount", "--strict", fixture: FIXTURE)
    assert_equal 1, status, lines.inspect
  end

  def test_a_private_method_does_not_fit
    edit(SIG) { _1.sub("class Shelf\n", "class Shelf\n  private def receipt: () -> String\n") }
    edit(RUBY) { _1.sub("class Shelf\n", "class Shelf\n  private def receipt = \"shelf\"\n\n") }
    status, lines, = tydy("rename", "_Paper#total", "amount", fixture: FIXTURE)
    assert_equal 0, status, lines.inspect
    assert_equal ["::Order#total", "::Refund#total"], lines.last.dig("result", "family")
  end

  def test_another_interface_that_more_classes_fit_is_refused
    edit(SIG) { _1.sub("class Shelf\n", "interface _Sum\n  def total: () -> Integer\nend\n\nclass Shelf\n") }
    assert_refused("the interface ::_Sum fits ::Order, ::Refund, ::Shelf, and a call through it reaches ::Order#total, ::Refund#total and also ::Shelf#total")
  end

  def test_a_class_that_fits_by_itself_is_refused
    edit(SIG) { _1 + "\nmodule Blank\n  def self.receipt: () -> String\n  def self.total: () -> Integer\nend\n" }
    edit(RUBY) { _1 + "\nmodule Blank\n  def self.receipt = \"\"\n  def self.total = 0\nend\n" }
    assert_refused("::Blank.total fits ::_Paper as well")
  end

  def test_a_class_the_rbs_does_not_know_is_refused
    edit(RUBY) { _1 + "\nclass Draft\n  def receipt = \"draft\"\n  def total = 0\nend\n" }
    assert_refused("this gives an object the method total, and the RBS does not know its class")
  end

  def test_a_class_whose_fit_the_rbs_does_not_declare_is_refused
    edit(RUBY) { _1.sub("class Shelf\n", "class Shelf\n  def receipt = \"shelf\"\n\n") }
    assert_refused("::Shelf has receipt, which the RBS does not declare")
  end

  def test_an_included_interface_that_more_classes_fit_names_the_one_to_rename
    edit(SIG) { _1.sub("interface _Paper\n  def receipt: () -> String\n  def total: () -> Integer\n", "interface _Sum\n  def total: () -> Integer\nend\n\ninterface _Paper\n  include _Sum\n  def receipt: () -> String\n") }
    assert_refused("the interface ::_Sum fits ::Order, ::Refund, ::Shelf")
    status, lines, = tydy("rename", "_Sum#total", "amount", "--write", fixture: FIXTURE)
    assert_equal 0, status, lines.inspect
    refute_match(/\btotal\b(?!\))/, file(SIG).gsub("@total", "").gsub("Integer total", ""))
  end

  def test_a_struct_the_rbs_does_not_know_is_refused
    edit(RUBY) { _1 + "\nPrinter.new.print(Struct.new(:receipt, :total).new(\"a\", 1))\n" }
    assert_refused("this gives an object the method total, and the RBS does not know its class")
  end

  def test_an_open_struct_is_refused
    edit(RUBY) { _1 + "\nPrinter.new.print(OpenStruct.new(receipt: \"a\", total: 1))\n" }
    assert_refused("this gives an object the method total, and the RBS does not know its class")
  end

  def test_an_interface_whose_methods_every_object_has_is_refused
    edit(SIG) { _1 + "\ninterface _Text\n  def to_s: () -> String\nend\n" }
    assert_refused("every object has the methods of ::_Text", "_Text#to_s")
  end

  def test_a_librarys_class_that_fits_is_refused
    edit(SIG) { _1 + "\ninterface _Long\n  def upcase: () -> String\n  def downcase: () -> String\nend\n" }
    assert_refused("is declared by a library, which tydy does not change", "_Long#upcase")
  end

  def test_a_method_the_interface_lacks_is_refused
    assert_refused("the interface ::_Paper has no method weight", "_Paper#weight")
  end

  def test_an_interface_no_class_fits_is_refused
    edit(SIG) { _1.sub("interface _Paper\n", "interface _Paper\n  def fold: () -> void\n") }
    assert_refused("no class of the RBS has every method of ::_Paper")
  end

  def test_a_name_the_interface_has_already_is_refused
    status, lines, = tydy("rename", "_Paper#total", "receipt", fixture: FIXTURE)
    assert_equal 1, status
    assert_includes lines.filter_map { _1.dig("blocker", "reason") }.join("\n"), "the interface ::_Paper has a method receipt already"
  end

  def test_an_interface_written_in_the_ruby_is_refused
    edit(RUBY) { "# @rbs!\n#   interface _Paper\n#     def total: () -> Integer\n#   end\n\n" + _1 }
    assert_refused("the interface ::_Paper is written in a comment of the Ruby")
  end

  def test_a_listed_interface_renames_what_it_lists
    edit(SIG) { _1.sub("interface _Paper", "%a{implemented_by: ::Order, ::Refund}\ninterface _Paper") }
    status, lines, = tydy("rename", "_Paper#total", "amount", "--write", fixture: FIXTURE)
    assert_equal 0, status, lines.inspect
    assert_empty lines.filter_map { _1.dig("assumption", "reason") }
  end

  def test_refs_lists_what_stands_behind_the_interface
    status, lines, = tydy("refs", "_Paper#total", fixture: FIXTURE)
    assert_equal 0, status, lines.inspect
    assert_equal ["::Order#total", "::Refund#total"], lines.last.dig("result", "family"), lines.inspect
    assert_equal ["::_Paper#total", true], lines.last["result"].values_at("method", "complete")
  end

  private

  def slip
    edit(SIG) { _1.sub("class Shelf\n", "interface _Slip\n  def stamp: () -> String\n  def total: () -> Integer\nend\n\nclass Shelf\n").sub("  def initialize: (Integer total) -> void\n", "  def initialize: (Integer total) -> void\n  def stamp: () -> String\n").sub("class Printer\n", "class Printer\n  def slip: (_Slip slip) -> Integer\n") }
    edit(RUBY) { _1.sub("class Order\n", "class Order\n  def stamp = \"\"\n\n").sub("class Printer\n", "class Printer\n  def slip(slip) = slip.total\n\n") }
  end

  def only_order
    edit(SIG) { _1.sub("class Refund\n  def total: () -> Integer\n", "class Refund\n").sub("class Shelf\n  def total: () -> Integer\n", "class Shelf\n").sub("  def count: (Shelf shelf) -> Integer\n", "") }
    edit(RUBY) { _1.sub("  def total\n    -5\n  end\n\n", "").sub("  def total\n    12\n  end\n", "").sub("\n  def count(shelf)\n    shelf.total\n  end\n", "") }
  end

  def printed(total)
    IO.popen([RbConfig.ruby, "-r", File.join(@copy, RUBY), "-e", "print Printer.new.reprint(Order.new(#{total}))"], &:read)
  end

  def edit(path)
    copy(FIXTURE)
    full = File.join(@copy, path)
    File.write(full, yield(File.read(full)))
  end

  def assert_refused(reason, method = "_Paper#total")
    status, lines, = tydy("rename", method, "amount", fixture: FIXTURE)
    assert_equal 1, status, lines.inspect
    assert_includes lines.filter_map { _1.dig("blocker", "reason") }.join("\n"), reason
  end
end
