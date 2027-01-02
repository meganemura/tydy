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
