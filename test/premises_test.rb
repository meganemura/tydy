# frozen_string_literal: true

require "test_helper"

class PremisesTest < Minitest::Test
  include FixtureProject

  def test_subjects_and_sites_are_exact
    report = Tydy::Premises.new(["::Item#total"], ["lib/shop.rb:8"])
    assert report.linked?("of" => "price of Item#total")
    assert report.linked?("types" => ["what ::Item#total hands its block"])
    assert report.linked?("subjects" => ["the result of Item#total"])
    assert report.linked?("at" => "lib/shop.rb:8")
    refute report.linked?("site" => "lib/shop.rb:80")
    refute report.linked?("method" => "Other::Item#total")
    refute report.linked?("method" => "::Item.total")
  end

  def test_rename_links_the_family_and_edited_lines_without_changing_the_plan
    copy
    path = File.join(@copy, "review.jsonl")
    rows = [
      { method: "Item#total", assumed: "The implementation is unchanged." },
      { subject: "the result of ::Gift#total", kind: "unread", what: "unknown call" },
      { subjects: ["Box#total"], declarations: [{ path: "sig/shop.rbs", line: 4 }] },
      { path: "lib/shop.rb", line: 8, message: "check the call" },
      { method: "Gift#totals", assumed: "another method" },
      { subject: "the result of ::Box#total", kind: "unread", what: "unrelated" }
    ]
    File.write(path, rows.map { JSON.generate(_1) }.join("\n"))
    status, lines, err = tydy("rename", "Item#total", "price_total", "--premises", path)
    assert_equal 0, status, err
    assert_equal [1, 2, 3, 4], kind(lines, "premise").map { _1.fetch("row") }
    assert_equal "unread", kind(lines, "premise")[1].dig("evidence", "kind")
    assert_equal({ "matched" => 4, "unmatched" => 2 }, kind(lines, "premises").first)
    assert_equal tydy("rename", "Item#total", "price_total")[1],
      lines.reject { _1.key?("premise") || _1.key?("premises") }
  end

  def test_bad_report_stops_a_write
    copy
    path = File.join(@copy, "review.jsonl")
    File.write(path, "{}\n[")
    status, _, err = tydy("rename", "Item#total", "price_total", "--premises", path, "--write")
    assert_equal 2, status
    assert_includes err, "review.jsonl:2"
    assert_equal original("lib/shop.rb"), file("lib/shop.rb")
  end
end
