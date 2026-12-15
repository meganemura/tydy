# frozen_string_literal: true

require "test_helper"
require "rbs"

# `refs --each` must answer each method as `refs METHOD` does, so a caller
# can swap one process a method for one process in all.
class RefsEachTest < Minitest::Test
  include FixtureProject

  # Every method the fixture's RBS declares, and names that fail in each
  # way: a method no class declares, and a name that is no method.
  def names
    Dir.glob("sig/**/*.rbs", base: File.join(FIXTURES, "shop")).sort.flat_map do |path|
      _, _, declarations = RBS::Parser.parse_signature(original(path))
      declarations.flat_map { methods_of(_1, []) }
    end.uniq + ["Item#totall", "total"]
  end

  def methods_of(declaration, outer)
    return [] unless declaration.is_a?(RBS::AST::Declarations::Class) || declaration.is_a?(RBS::AST::Declarations::Module)

    owner = (outer + [declaration.name.to_s]).join("::")
    declaration.members.flat_map do |member|
      case member
      when RBS::AST::Members::MethodDefinition
        separators = { instance: ["#"], singleton: ["."], singleton_instance: ["#", "."] }.fetch(member.kind)
        separators.map { "#{owner}#{_1}#{member.name}" }
      when RBS::AST::Members::AttrReader then ["#{owner}##{member.name}"]
      when RBS::AST::Members::AttrWriter then ["#{owner}##{member.name}="]
      when RBS::AST::Members::AttrAccessor then ["#{owner}##{member.name}", "#{owner}##{member.name}="]
      else methods_of(member, outer + [declaration.name.to_s])
      end
    end
  end

  def test_each_method_gives_the_lines_and_status_of_refs_alone
    tydy()
    calls = File.join(@copy, "calls.json")
    File.write(calls, JSON.generate(Tydy::Calls.check(@copy, command: [ENV.fetch("TYDY_TEST_CHECKER", "steep")]).json))
    list = File.join(@copy, "methods.txt")
    File.write(list, names.join("\n") + "\n")

    out = StringIO.new
    status = Tydy::CLI.new(out, StringIO.new).run(["refs", "--each", list, "--root", @copy, "--calls", calls])
    records = out.string.lines.map { JSON.parse(_1) }

    assert_equal names, records.map { _1["method"] }
    assert_operator names.size, :>, 100
    alone = names.map do |name|
      out = StringIO.new
      err = StringIO.new
      [Tydy::CLI.new(out, err).run(["refs", name, "--root", @copy, "--calls", calls]), out.string, err.string]
    end
    records.zip(alone).each do |record, (exit, out, err)|
      assert_equal exit, record["exit"], record["method"]
      assert_equal out, record["lines"].map { JSON.generate(_1) + "\n" }.join, record["method"]
      assert_equal err, record["error"] ? "tydy: #{record["error"]}\n" : "", record["method"]
    end
    assert_equal 1, status
    assert_equal 2, records.last["exit"]
    assert_equal false, records[-2]["lines"].last.dig("result", "complete")
  end

  def test_reads_the_methods_from_stdin
    tydy()
    stdin = $stdin
    $stdin = StringIO.new("Item#total\n\nBox#total\n")
    status, lines, = tydy("refs", "--each", "-")

    assert_equal 0, status
    assert_equal [["Item#total", 0], ["Box#total", 0]], lines.map { [_1["method"], _1["exit"]] }
  ensure
    $stdin = stdin
  end

  def test_takes_no_method_beside_the_file
    status, _, err = tydy("refs", "Item#total", "--each", "-")

    assert_equal 2, status
    assert_includes err, "takes no METHOD"
  end
end
