# frozen_string_literal: true

require "test_helper"

class UnifyOverloadsTest < Minitest::Test
  include FixtureProject

  SIG = "sig/parcel_tag.rbs"
  SRC = "lib/parcel_tag.rb"
  COMMAND = ["unify-overloads", "ParcelTag#caption"].freeze

  def test_plan_then_write_keeps_ruby_and_an_unrelated_method
    status, lines, = tydy(*COMMAND)
    assert_equal 0, status, lines.inspect
    assert_equal "possible", lines.last.dig("result", "verdict")
    assert_equal original(SIG), file(SIG)
    assert_equal "1sale", run_tag
    other = original(SIG).sub("ParcelTag", "PriceTag")
    File.write(File.join(@copy, "sig/price_tag.rbs"), other)
    status, lines, = tydy(*COMMAND, "--write")
    assert_equal 0, status, lines.inspect
    assert_equal "checked", lines.last.dig("result", "proof")
    assert_equal original(SIG).sub(/\(Integer code\).*\n.*String/, "((Integer | Symbol) code) -> String"), file(SIG)
    assert_equal original(SRC), file(SRC)
    assert_equal other, file("sig/price_tag.rbs")
    assert_equal "1sale", run_tag
  end

  def test_resolves_names_before_comparing_and_keeps_the_first_spelling
    tydy()
    rbs = original(SIG).sub("Integer code", "String, Integer").sub("Symbol code", "::String, Symbol").sub(/String\nend/, "::String\nend")
    ruby = original(SRC).gsub("caption(", 'caption("size", ').sub('def caption("size", code)', 'def caption(size, code)').sub("private def", "private\n  def")
    File.write(File.join(@copy, SRC), ruby)
    File.write(File.join(@copy, SIG), "# 商品\n\n#{rbs}")
    status, lines, = tydy(*COMMAND, "--write")
    assert_equal 0, status, lines.inspect
    assert_includes file(SIG), "private def caption: (String, Integer | Symbol) -> String"
    assert_equal "1sale", run_tag
  end

  def test_refuses_correlated_inputs_or_results
    refused(original(SIG).sub("Integer code", "String, Integer code").sub("Symbol code", "Integer, Symbol code"), "2 argument types")
    refused(original(SIG).sub(/String\nend/, "Symbol\nend"), "return types")
    refused(original(SIG).sub("Symbol code", "Symbol name"), "parameter names")
    refused(original(SIG).sub("Symbol code", "::Integer code"), "0 argument types")
  end

  def test_refuses_other_shapes
    refused(original(SIG).sub("Symbol code", "untyped code"), "concrete")
    refused(original(SIG).sub("Symbol code", "code: Symbol"), "positional")
    refused(original(SIG).sub("(Symbol code)", "[A] (A code)"), "generics")
    refused(original(SIG).sub("(Integer code)", "(Integer code) { () -> String }"), "blocks")
    refused(original(SIG).sub("\nend", "\n                     | (String code) -> String\nend"), "exactly two")
  end

  def test_refuses_public_and_inherited_contracts
    refused(original(SIG).sub("private def", "def"), "public")
    refused(original(SIG) + "class ExpressTag < ParcelTag\n  private def caption: (Symbol code) -> String\nend\n", "inheritance")
    File.write(File.join(@copy, SRC), original(SRC).sub("private def", "def"))
    refused(original(SIG), "private Ruby")
    File.write(File.join(@copy, SRC), original(SRC).sub("\nend", "\n  public :caption\nend"))
    refused(original(SIG), "private Ruby")
    File.write(File.join(@copy, "shop.gemspec"), "")
    refused(original(SIG), "gem")
  end

  def test_refuses_generated_or_documented_signatures
    refused("# Generated from lib/parcel_tag.rb\n" + original(SIG), "generator")
    refused(original(SIG).sub("private def", "# Print the code.\n  private def"), "comment")
    refused(original(SIG).sub("Integer code) -> String", "Integer code) -> String # numeric"), "comment")
    refused(original(SIG).sub("private def", "%a{example}\n  private def"), "annotated")
  end

  def test_a_lost_diagnostic_for_an_existing_union_argument_restores_the_file
    tydy()
    ruby = original(SRC).sub("text = caption(1) + caption(:sale)", "text(code) = caption(code)")
    rbs = original(SIG).sub("text: ()", "text: (Integer | Symbol)")
    File.write(File.join(@copy, SRC), ruby)
    File.write(File.join(@copy, SIG), rbs)
    status, lines, = tydy(*COMMAND, "--write")
    assert_equal 3, status, lines.inspect
    assert kind(lines, "difference").any? { _1["key"].include?("Ruby::UnresolvedOverloading") && _1["after"] == 0 }
    assert_equal rbs, file(SIG)
    assert_equal ruby, file(SRC)
  end

  def test_rejects_a_calls_snapshot
    status, _, err = tydy(*COMMAND, "--calls", "stale.json")
    assert_equal 2, status
    assert_includes err, "omit --calls"
  end

  private

  def run_tag
    klass = Module.new.module_eval("#{file(SRC)}\nParcelTag")
    assert klass.private_method_defined?(:caption)
    klass.new.text
  end

  def refused(rbs, reason)
    tydy()
    File.write(File.join(@copy, SIG), rbs)
    status, lines, = tydy(*COMMAND, "--write")
    assert_equal 1, status, lines.inspect
    assert_includes kind(lines, "blocker").first.values_at("reason", "fix").join(" "), reason
    assert_equal rbs, file(SIG)
  end
end
