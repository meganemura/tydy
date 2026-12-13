# frozen_string_literal: true

require_relative "../support/paths"

require "json"
require "open3"

item = { owner: "Item", before: ["total"], after: ["price_total"] }
gift = { owner: "Gift", before: [], after: [] }
request = { id: "inherited", oldName: "total", newName: "price_total", family: %w[Item Gift],
            sentBefore: "total", sentAfter: "price_total", chain: [gift, item] }

invalid = [
  ["{", nil],
  [JSON.generate(request).sub('{', '{"id":"other",'), nil],
  [JSON.generate(request).sub('"owner":', '"own\\u0065r":"X","owner":'), request[:id]],
  [JSON.generate(request).sub('{', '{"family":[], '), request[:id]],
  ["", nil],
  [JSON.generate(request.merge(id: 1)), nil],
  *[request.except(:sentBefore), request.merge(unknown: true), request.merge(family: []),
    request.merge(chain: [gift, gift]), request.merge(chain: [item.merge(owner: "")]),
    request.merge(chain: [item.merge(hidden: true)])].map { [JSON.generate(_1), request[:id]] }
]
# Only the edit checker cares whether the destination was occupied on a
# farther ancestor, or whether an unrelated method disappeared.
reordered = item.merge(before: %w[total label], after: %w[label price_total])
occupied = item.merge(before: ["price_total"])
cases = [
  [request, [], []],
  [request.merge(id: '}"id": { "id":'), [], []],
  [request.merge(id: "captured", chain: [gift.merge(after: ["price_total"]), item]), ["owner"], ["table_edits"]],
  [request.merge(id: "unchanged", sentAfter: "total", chain: [item.merge(after: ["total"])]), ["name"], ["table_edits"]],
  [request.merge(id: "stale", sentAfter: "total"), %w[name owner], []],
  [request.merge(id: "unresolved", chain: [gift]), ["before_missing"], []],
  [request.merge(id: "reordered", chain: [reordered]), [], []],
  [request.merge(id: "lost", chain: [reordered.merge(after: ["price_total"])]), [], ["table_edits"]],
  [request.merge(id: "duplicate", chain: [item.merge(after: %w[price_total price_total])]), [], ["table_edits"]],
  [request.merge(id: "occupied", chain: [item.merge(owner: "Gift"), occupied]), [], ["fresh"]]
]
input = invalid.map(&:first) + cases.map { |req, _| JSON.generate(req) }
bin = File.join(VerificationPaths::LEAN, ".lake/build/bin/rename-check")
[[], ["--edits"]].each do |args|
  out, err, status = Open3.capture3(bin, *args, stdin_data: input.join("\n"))
  abort err unless status.success?
  lines = out.lines.map { JSON.parse(_1, symbolize_names: true) }
  invalid.each do |bad, id|
    result = lines.shift
    next if result&.keys&.sort == %i[error id] && result[:id] == id && result[:error].is_a?(String)

    abort "Expected an input error for #{bad.inspect}, got #{result.inspect}"
  end
  cases.each do |req, dispatch, edits|
    failed = args.empty? ? dispatch : dispatch + edits
    expected = { id: req[:id], ok: failed.empty?, failed: }
    actual = lines.shift
    abort "Expected #{expected.inspect}, got #{actual.inspect}" unless actual == expected
  end
  abort "Unexpected trailing output" unless lines.empty?
end
puts "Both modes passed #{cases.size} cases and #{invalid.size} invalid inputs."
