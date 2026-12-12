# frozen_string_literal: true

require "json"
require "open3"

item = { owner: "Item", before: ["total"], after: ["price_total"] }
gift = { owner: "Gift", before: [], after: [] }
request = { id: "inherited", oldName: "total", newName: "price_total", family: %w[Item Gift],
            sentBefore: "total", sentAfter: "price_total", chain: [gift, item] }

invalid = [
  ["{", nil],
  ["", nil],
  [JSON.generate(request.merge(id: 1)), nil],
  *[request.except(:sentBefore), request.merge(unknown: true), request.merge(family: []),
    request.merge(chain: [gift, gift]), request.merge(chain: [item.merge(owner: "")]),
    request.merge(chain: [item.merge(hidden: true)])].map { [JSON.generate(_1), request[:id]] }
]
cases = [
  [request, []],
  [request.merge(id: "captured", chain: [gift.merge(after: ["price_total"]), item]), ["owner"]],
  [request.merge(id: "unchanged", sentAfter: "total", chain: [item.merge(after: ["total"])]), ["name"]],
  [request.merge(id: "stale", sentAfter: "total"), %w[name owner]],
  [request.merge(id: "unresolved", chain: [gift]), ["before_missing"]]
]
input = invalid.map(&:first) + cases.map { |req, _| JSON.generate(req) }
bin = File.expand_path(".lake/build/bin/rename-check", __dir__)
out, err, status = Open3.capture3(bin, stdin_data: input.join("\n"))
abort err unless status.success?
lines = out.lines.map { JSON.parse(_1, symbolize_names: true) }
invalid.each do |bad, id|
  result = lines.shift
  next if result&.keys&.sort == %i[error id] && result[:id] == id && result[:error].is_a?(String)

  abort "Expected an input error for #{bad.inspect}, got #{result.inspect}"
end
cases.each do |req, failed|
  expected = { id: req[:id], ok: failed.empty?, failed: }
  actual = lines.shift
  abort "Expected #{expected.inspect}, got #{actual.inspect}" unless actual == expected
end
abort "Unexpected trailing output" unless lines.empty?
puts "Passed #{cases.size} dispatch checks and #{invalid.size} invalid inputs."
