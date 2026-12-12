# frozen_string_literal: true

# Replay the shop's actual ProductCode split and check the rest of its file separately.
require_relative "split_fixture"

SHOP = File.expand_path("../../test/fixtures/shop", __dir__) #: String
SOURCE = File.read("#{SHOP}/lib/product_code.rb") #: String
SIGNATURE = File.read("#{SHOP}/sig/product_code.rbs") #: String

# Only plain shop literals can enter Lean source. Keep the argument kind as well as its value.
#: (Prism::CallNode call) -> String
def invocation(call)
  name = call.name
  DirectShop.require_shape(!call.block && call.call_operator == (%i[> ==].include?(name) ? nil : "."))
  args = call.arguments&.arguments || []
  case name
  when :size, :last, :pop
    DirectShop.require_shape(args.empty?)
    argument = ".none"
  when :>
    DirectShop.require_shape(args.size == 1 && args.first.is_a?(Prism::IntegerNode))
    argument = ".int (#{args.first.value})"
  when :split, :delete_prefix, :join, :==
    literal = args.first
    DirectShop.require_shape(args.size == 1 && literal.is_a?(Prism::StringNode) &&
                             %w[" '].include?(literal.opening) && /\A[A-Za-z0-9 &+:\/_-]*\z/.match?(literal.unescaped))
    argument = ".str #{literal.unescaped.dump}"
  else
    DirectShop.require_shape(false)
  end
  "⟨#{name.to_s.dump}, #{argument}⟩"
end

#: (Prism::Node node) -> String
def expression(node)
  calls = []
  while node.is_a?(Prism::CallNode)
    calls.unshift(invocation(node))
    node = node.receiver
  end
  "#{SplitFixture.read_local(node)} [#{calls.join(', ')}]"
end

# A guarded effect falls through. A guarded return replaces the continuation.
#: (Prism::IfNode node, String rest) -> String
def conditional(node, rest)
  statements = node.statements
  DirectShop.require_shape(!node.subsequent && statements.is_a?(Prism::StatementsNode) && statements.body.size == 1)
  action = statements.body.first
  if action.is_a?(Prism::ReturnNode)
    DirectShop.require_shape(action.arguments&.arguments&.size == 1)
    yes = ".done #{expression(action.arguments.arguments.first)}"
  else
    DirectShop.require_shape(action.is_a?(Prism::CallNode))
    yes = ".perform #{expression(action)} (#{rest})"
  end
  ".branch #{expression(node.predicate)}\n    (#{yes})\n    (#{rest})"
end

#: (String source, String signature) -> String
def extract(source, signature)
  DirectShop.require_shape(signature == SIGNATURE)
  member = RBS::Parser.parse_signature(signature).last.first.members.first
  DirectShop.require_shape(member.name == :describe && member.overloads.first.method_type.to_s == "(String) -> String")
  body = SplitFixture.definition(source, :describe, 2).body
  old = SplitFixture.definition(SOURCE, :describe, 2).body.location
  DirectShop.require_shape(source.byteslice(0...body.location.start_offset) == SOURCE.byteslice(0...old.start_offset) &&
                           source.byteslice(body.location.end_offset..) == SOURCE.byteslice(old.end_offset..))
  *statements, result = body.body
  statements.reverse_each.reduce(".done #{expression(result)}") do |rest, statement|
    next conditional(statement, rest) if statement.is_a?(Prism::IfNode)
    DirectShop.require_shape(statement.is_a?(Prism::LocalVariableWriteNode) && statement.depth.zero?)
    ".assign #{Certificate.name(statement.name.to_s)} #{expression(statement.value)}\n    (#{rest})"
  end
end

# Wrap only the test input and its split results. Built-in Array calls can bypass TracePoint.
#: (String input, Array[Symbol] log, bool fail_pop) -> String
def watch(input, log, fail_pop)
  input.define_singleton_method(:delete_prefix) do |prefix|
    log << :delete_prefix
    # The next split must consume this returned string.
    watch(super(prefix), log, fail_pop)
  end
  input.define_singleton_method(:split) do |separator|
    log << :split
    array = super(separator)
    %i[size last pop join].each do |name|
      array.define_singleton_method(name) do |*args|
        log << name
        result = super(*args)
        if fail_pop && name == :pop
          abort "expected pop to mutate before raising" unless self == %w[Shop Tea]
          raise ArgumentError
        end
        result
      end
    end
    array
  end
  input
end

#: (String source, String text, ?bool fail_pop) -> untyped
def observe(source, text, fail_pop = false)
  shop = Module.new
  shop.module_eval(source)
  code = shop::ProductCode.new
  log = []
  result = begin
    code.describe(watch(text.dup, log, fail_pop))
  rescue ArgumentError => error
    error.class
  end
  abort "probe changed result" unless fail_pop || result == code.describe(text)
  [result, log]
end

source, signature = SplitFixture.split(SOURCE, SIGNATURE, 7)
original = extract(SOURCE, SIGNATURE)
certificate = SplitFixture.render(original, extract(source, signature), "Catalog")
expected = SOURCE.lines.map.with_index { |line, i| (6..8).cover?(i) ? line.gsub("parts", "segments") : line }.join
abort "unexpected edit" unless source == expected
if ARGV == ["--certificate"]
  print certificate
  exit
end
abort "unknown option" unless ARGV.empty?
abort "stale Catalog.lean" unless certificate == File.read(File.join(__dir__, "Catalog.lean"))
DirectShop.replay(certificate, true)
bundle = "Tea & Jam"
item = "::Shop::Tea::Item"
path = %i[split size delete_prefix split last]
[SOURCE, source].each do |ruby|
  abort "bundle" unless observe(ruby, bundle) == ["Tea + Jam", %i[split size join]]
  abort "keep" unless observe(ruby, "::Shop::Tea") == ["Shop/Tea", path + [:join]]
  abort "pop" unless observe(ruby, item) == ["Shop/Tea", path + %i[pop join]]
  abort "pop raised" unless observe(ruby, item, true) == [ArgumentError, path + [:pop]]
end

swapped = source.sub("segments.pop if segments.last", "segments.last if segments.pop")
abort "ordering probe" unless observe(swapped, item) == ["Shop/Tea", %i[split size delete_prefix split pop last join]]
mutants = {
  source.sub("size > 1", "size > 2") => bundle,
  source.sub('" + "', '" - "') => bundle,
  source.sub('join("/")', 'join(":")') => item,
  source.sub("segments.last", "parts.last") => item,
  source.sub("segments.pop", "parts.pop") => item,
  source.sub("segments.pop", "segments.size") => item,
  source.sub(/    segments\.pop if .*$/, "") => item,
  swapped => item
}
mutants.each do |mutant, input|
  SplitFixture.reject_mutant(SplitFixture.render(original, extract(mutant, signature), "Catalog"))
  abort "unobserved mutation" if observe(mutant, input) == observe(source, input)
end

invalid = ["segments&.pop", "segments.pop(1)", "segments.pop {}", "binding", "segments.public_send(:pop)"].map do |op|
  [source.sub("segments.pop", op), signature]
end
invalid << [source.sub('join("/")', "join(text)"), signature]
invalid << [source.sub("count = 2", "count = 3"), signature]
invalid << [source, signature.sub("[Integer, Integer]", "untyped")]
invalid.each do |ruby, rbs|
  extract(ruby, rbs)
  abort "accepted unsupported catalog change"
rescue ArgumentError => error
  raise unless error.message == "unsupported shop fixture"
end
puts "Preserved ProductCode#describe. Rejected #{mutants.size} changed programs and #{invalid.size} unsupported inputs."
