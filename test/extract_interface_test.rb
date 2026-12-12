# frozen_string_literal: true

require "test_helper"

class ExtractInterfaceTest < Minitest::Test
  include FixtureProject

  SOURCE = "lib/catalog_board.rb"
  SIGNATURE = "sig/catalog_board.rbs"
  COMMAND = ["extract-interface", "CatalogBoard#heading", "book", "_Title"].freeze

  def test_suggests_only_used_methods_and_shows_the_change_in_dispatch
    status, lines, = tydy(*COMMAND)
    assert_equal 0, status, lines.inspect
    assert_equal original(SOURCE), file(SOURCE)
    assert_equal original(SIGNATURE), file(SIGNATURE)
    assert_equal "suggested", lines.last.dig("result", "verdict")
    assert_includes lines.last.dig("result", "warning"), "refs and rename"
    candidate = lines.first.fetch("candidate")
    assert_equal ["::Booklet", "::Brochure"], candidate.fetch("exact_matches")
    assert_equal "interface _Title\n  def title: () -> ::String\nend", candidate.fetch("interface")
    assert_equal "(::_Title book) -> ::String", candidate.fetch("signature")
    mapping = kind(lines, "mapping").fetch(0)
    assert_equal [SOURCE, 2, 23, "::Booklet#title", "::_Title#title"], mapping.values_at("path", "line", "column", "from", "to")

    # Apply the suggestion ourselves in this test copy. The call loses
    # its concrete target despite keeping the same result type.
    before = Tydy::SteepCalls.check(@copy)
    changed = file(SIGNATURE).sub("(Booklet book) -> String", candidate.fetch("signature"))
    File.write(File.join(@copy, SIGNATURE), changed + "\n" + candidate.fetch("interface") + "\n")
    after = Tydy::SteepCalls.check(@copy)
    assert_equal before.diagnostics, after.diagnostics
    assert_equal before.untyped_paths, after.untyped_paths
    a, b = [before, after].map { |calls| calls.named("title").find { _1.path == SOURCE && _1.line == 2 } }
    assert_equal [mapping["from"]], a.decls
    assert_equal [mapping["to"]], b.decls
    assert_equal a.data["return_type"], b.data["return_type"]
    shop = Module.new
    shop.module_eval(file(SOURCE))
    board = shop.const_get(:CatalogBoard).new
    assert_equal "Teas", board.heading(shop.const_get(:Booklet).new)
    assert_equal "Gifts", board.heading(shop.const_get(:Brochure).new)
  end

  def test_preserves_distinct_sites_but_emits_one_member_and_checks_argument_types
    tydy()
    ruby = original(SOURCE).sub("book.title", 'book.prefixed("a") + book.prefixed("b")')
    File.write(File.join(@copy, SOURCE), ruby)
    status, lines, = tydy(*COMMAND)
    assert_equal 0, status, lines.inspect
    candidate = lines.first.fetch("candidate")
    assert_equal ["::Booklet", "::Brochure"], candidate["exact_matches"]
    assert_equal 1, candidate["interface"].scan("def prefixed").size
    assert_includes candidate["interface"], "(::String prefix) -> ::String"
    assert_equal 2, kind(lines, "mapping").map { _1["column"] }.uniq.size
    assert_equal ruby, file(SOURCE)
  end

  def test_substitutes_the_receivers_type_arguments
    tydy()
    rbs = original(SIGNATURE).sub("Booklet book", "Booklet[String] book").sub("class Booklet", "class Booklet[A]").sub("title: () -> String", "title: () -> A")
    File.write(File.join(@copy, SIGNATURE), rbs)
    status, lines, = tydy(*COMMAND)
    assert_equal 0, status, lines.inspect
    assert_equal "::Booklet[::String]", lines.first.dig("candidate", "from")
    assert_equal "() -> ::String", lines[1].dig("mapping", "signature")
  end

  def test_refuses_escapes_reassignments_reflection_and_unknown_operations
    tydy()
    bodies = %w[book @saved=book copy(book) book.to_s book.is_a?(String) book.unknown] +
      ["book = Booklet.new; book.title", "book.title; binding", "[1].map { book.title }"]
    ruby = bodies.each_with_index.map { |body, i| "  def show#{i}(book); #{body}; end" }
    rbs = bodies.each_index.map { |i| "  def show#{i}: (Booklet book) -> String" }
    File.write(File.join(@copy, SOURCE), original(SOURCE).sub("  def heading(book) = book.title", ruby.join("\n")))
    File.write(File.join(@copy, SIGNATURE), original(SIGNATURE).sub("  def heading: (Booklet book) -> String", rbs.join("\n")))
    calls = Tydy::SteepCalls.check(@copy)
    source = Tydy::Source.new(@copy, calls.ruby_paths)
    bodies.each_with_index do |body, i|
      plan = Tydy::ExtractInterface.new(calls, source, Tydy::Target.parse("CatalogBoard#show#{i}"), param: "book", name: "_Title")
      assert_nil plan.candidate, body
      refute_empty plan.blockers, body
      refute_empty plan.blockers.first.fix, body
    end
  end

  def test_refuses_an_existing_name_and_an_overloaded_method
    tydy()
    rbs = original(SIGNATURE).sub("title: () -> String", "title: () -> String\n           | (Integer) -> String") + "\ninterface _Taken\nend\n"
    File.write(File.join(@copy, SIGNATURE), rbs)
    status, lines, = tydy(*COMMAND)
    assert_equal 1, status, lines.inspect
    assert_includes lines.first.dig("blocker", "fix"), "overloads"
    status, lines, = tydy(*COMMAND.first(3), "_Taken")
    assert_equal 1, status
    assert_includes lines.first.dig("blocker", "reason"), "already exists"
    assert_equal rbs, file(SIGNATURE)
  end

  def test_rejects_signatures_that_cannot_move_to_an_interface
    tydy()
    ruby = original(SOURCE).sub("class CatalogBoard", <<~CODE.chomp)
      class CatalogBoard
        def copy(book) = book.copy
        def join(book) = book.join
        def secret(book) = book.secret
    CODE
    rbs = original(SIGNATURE).sub("class CatalogBoard", <<~RBS.chomp)
      class CatalogBoard
        def copy: (Booklet) -> Booklet
        def join: (Booklet) -> String
        def secret: (Booklet) -> String
    RBS
    rbs = rbs.sub("class Booklet", <<~RBS.chomp)
      class Booklet
        def copy: () -> self
        def join: (*String) -> String
        private def secret: () -> String
    RBS
    File.write(File.join(@copy, SOURCE), ruby)
    File.write(File.join(@copy, SIGNATURE), rbs)
    calls = Tydy::SteepCalls.check(@copy)
    source = Tydy::Source.new(@copy, calls.ruby_paths)
    %w[copy join secret].each do |name|
      plan = Tydy::ExtractInterface.new(calls, source, Tydy::Target.parse("CatalogBoard##{name}"), param: "book", name: "_Title")
      assert_nil plan.candidate
      assert_includes plan.blockers.first.reason, "Booklet##{name}"
    end
  end

  def test_never_writes_or_uses_a_snapshot
    %w[--write --calls=old.json].each do |option|
      status, _, err = tydy(*COMMAND, option)
      assert_equal 2, status
      assert_includes err, "omit #{option.split('=').first}"
      assert_equal original(SIGNATURE), file(SIGNATURE)
    end
  end
end
