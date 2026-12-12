# frozen_string_literal: true

require_relative "test_helper"

class PreserveObjectTest < Minitest::Test
  include FixtureProject

  RUBY_PATH = "lib/shipping.rb"
  SIG_PATH = "sig/shipping.rbs"

  def setup
    tydy(fixture: "whole")
  end

  def change(path, from, to)
    text = file(path)
    assert_includes text, from
    File.write(File.join(@copy, path), text.sub(from, to))
  end

  def query(*args)
    before = [file(RUBY_PATH), file(SIG_PATH)]
    result = tydy("preserve-object", "Shipping#area", *args)
    assert_equal before, [file(RUBY_PATH), file(SIG_PATH)]
    result
  end

  def refused(reason = nil)
    status, lines, = query
    assert_equal 1, status
    assert_empty kind(lines, "candidate")
    assert_includes kind(lines, "blocker").map { _1.fetch("reason") }.join(" "), reason if reason
    kind(lines, "blocker")
  end

  def test_lists_every_matching_call_and_keeps_the_other_declaration
    status, lines, = query
    assert_equal 0, status
    assert_equal %w[parcel box], kind(lines, "site").map { _1.fetch("object") }
    proposal = kind(lines, "candidate").fetch(0)
    assert_equal ["w = parcel.width", "h = parcel.height"], proposal.fetch("entry")
    assert_equal %w[::Parcel#width ::Parcel#height], proposal.fetch("readers")
    assert_equal "private def area: (::Parcel parcel) -> ::Integer", proposal.fetch("rbs")
    assert_includes lines.last.dig("result", "warning"), "whole object"
  end

  def test_reads_once_in_order_and_preserves_an_exception
    _, lines, = query
    proposal = kind(lines, "candidate").fetch(0)
    changed = file(RUBY_PATH).gsub(/area\((\w+)\.width, \w+\.height\)/, 'area(\1)')
      .sub("def area(w, h)", "def area(#{proposal.fetch('object')})\n    #{proposal.fetch('entry').join("\n    ")}")
    expected = [[6, [:width, :height]], ["bad width", [:width]]]
    [file(RUBY_PATH), changed].each do |src|
      shop = Module.new
      shop.module_eval(src)
      shipping = shop.const_get(:Shipping).new
      actual = [false, true].map do |fail_width|
        log = []
        parcel = Object.new
        parcel.define_singleton_method(:width) { log << :width; raise "bad width" if fail_width; 2 }
        parcel.define_singleton_method(:height) { log << :height; 3 }
        begin
          [shipping.quote(parcel), log]
        rescue RuntimeError => e
          [e.message, log]
        end
      end
      assert_equal expected, actual
    end
  end

  def test_a_later_mutation_would_change_the_first_read
    point = Struct.new(:x, :y)
    bump = ->(q) { q.x += 1 }
    f = ->(a, b, c) { [a, b, c] }
    g = ->(q, c) { [q.x, q.y, c] }
    q = point.new(1, 2)
    assert_equal [1, 2, 2], f.call(q.x, q.y, bump.call(q))
    q = point.new(1, 2)
    assert_equal [2, 2, 2], g.call(q, bump.call(q))
    change(RUBY_PATH, "area(parcel.width, parcel.height)", "area(parcel.width, parcel.height, bump(parcel))")
    change(RUBY_PATH, "area(box.width, box.height)", "area(box.width, box.height, 1)")
    change(RUBY_PATH, "def area(w, h)", "def bump(parcel) = 1\n  def area(w, h, extra)")
    change(SIG_PATH, "private def area: (Integer, Integer)", "private def bump: (Parcel) -> Integer\n  private def area: (Integer, Integer, Integer)")
    refused("later argument")
  end

  def test_mixed_calls_report_the_incompatible_site
    change(RUBY_PATH, "area(box.width, box.height)", "area(1, 2)")
    assert_equal 16, refused("one local").first.fetch("line")
  end

  def test_rejects_reversed_reader_order
    change(RUBY_PATH, "area(box.width, box.height)", "area(box.height, box.width)")
    refused("different methods")
  end

  def test_rejects_non_adjacent_arguments
    change(RUBY_PATH, "area(box.width, box.height)", "area(box.width, 1, box.height)")
    change(RUBY_PATH, "area(parcel.width, parcel.height)", "area(parcel.width, 1, parcel.height)")
    change(RUBY_PATH, "def area(w, h)", "def area(w, extra, h)")
    change(SIG_PATH, "private def area: (Integer, Integer)", "private def area: (Integer, Integer, Integer)")
    refused("separates")
  end

  def test_rejects_a_block_even_when_the_signature_accepts_it
    change(SIG_PATH, "private def area: (Integer, Integer)", "private def area: (Integer, Integer) ?{ () -> nil }")
    change(RUBY_PATH, "area(box.width, box.height)", "area(box.width, box.height) { nil }")
    refused("block")
  end

  def test_does_not_skip_a_splat_the_checker_cannot_resolve
    change(RUBY_PATH, "area(box.width, box.height)", "area(*[box.width, box.height])")
    assert_equal 16, refused.first.fetch("line")
  end

  def test_stops_on_a_reader_override
    File.open(File.join(@copy, SIG_PATH), "a") { _1.puts "class LargeParcel < Parcel\n  def width: () -> Integer\nend" }
    refused("reader")
  end

  def test_refuses_private_rbs_for_a_public_method
    change(RUBY_PATH, "  private", "  public")
    refused("private")
  end

  def test_stops_on_an_indirect_reference
    change(RUBY_PATH, "    area(box.width", "    send(:area, 1, 2)\n    area(box.width")
    refused
  end

  def test_only_accepts_a_live_read_only_query
    assert_equal 2, query("--write").first
    assert_equal 2, query("--calls", "missing.json").first
    assert_equal 2, tydy("preserve-object").first
  end
end
