# frozen_string_literal: true

require_relative "../support/paths"

# Exercise the model against CRuby dispatch. Each generated method returns its
# defining class's label so the test does not reimplement ancestor lookup.
require "json"
require "open3"

NAMES = %w[total price_total].freeze #: Array[String]
OWNERS = %w[Gift Item].freeze #: Array[String]
FAMILIES = [OWNERS, ["Cart"]].freeze #: Array[Array[String]]

#: (Array[Array[String]] methods) -> Hash[String, String?]
def snapshot(methods)
  klass = OWNERS.zip(methods).reverse_each.reduce(Object) do |parent, (owner, names)|
    Class.new(parent) do
      names.each { |name| define_method(name) { owner } }
    end
  end
  receiver = klass.new
  NAMES.to_h do |name|
    [name, receiver.respond_to?(name) ? receiver.public_send(name) : nil]
  end
end

# Explore every before/after method table, including broken rewrites, for
# a two-class chain with two possible names. The target can be unrelated.
sets = (0..NAMES.size).flat_map { |size| NAMES.combination(size).to_a }
tables = sets.product(sets).to_h { |methods| [methods, snapshot(methods)] }
cases = tables.keys.product(tables.keys, NAMES, NAMES, FAMILIES)
bin = File.join(VerificationPaths::LEAN, ".lake/build/bin/rename-check")
Open3.popen2(bin) do |stdin, stdout, wait|
  cases.each_with_index do |(before, after, sent, rewritten, family), i|
    chain = OWNERS.each_with_index.map do |owner, j|
      { owner:, before: before[j], after: after[j] }
    end
    id = i.to_s
    request = { id:, oldName: NAMES.first, newName: NAMES.last, family:,
                sentBefore: sent, sentAfter: rewritten, chain: }
    stdin.puts JSON.generate(request)
    result = JSON.parse(stdout.readline)
    original = tables.fetch(before).fetch(sent)
    actual = tables.fetch(after).fetch(rewritten)
    expected_name = sent == NAMES.first && family.include?(original) ? NAMES.last : sent
    ok = !original.nil? && original == actual && rewritten == expected_name
    next if result["id"] == id && result["ok"] == ok && !result.key?("error")

    abort "Expected ok=#{ok} for #{request.inspect}, got #{result.inspect}"
  end
  stdin.close
  abort "Unexpected trailing output" unless stdout.read.empty?
  abort "rename-check failed" unless wait.value.success?
end
puts "CRuby and rename-check agreed on #{cases.size} cases."
