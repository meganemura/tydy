# frozen_string_literal: true

require_relative "../support/paths"

# Validate the actual split in ProductCode and challenge its data flow with stale reads.
require_relative "split_fixture"

SOURCE = <<~CODE.freeze #: String
  class ProductCode
    def normalize(text)
      parts = text
      parts = parts.strip
      parts = parts.upcase
      parts
    end
  end
CODE
GUARDED = <<~CODE.freeze #: String
  class ProductCode
    def normalize(text)
      parts = text.strip
      return text if parts.empty?
      parts = parts.upcase
      parts
    end
  end
CODE
SIGNATURE = <<~RBS.freeze #: String
  class ProductCode
    def normalize: (String text) -> String
  end
RBS

# The return and fall-through branches share the same incoming bindings.
#: (Prism::IfNode node, String rest) -> String
def early_return(node, rest)
  test = node.predicate
  DirectShop.require_shape(test.is_a?(Prism::CallNode) && test.name == :empty? &&
                           test.call_operator == "." && !test.arguments && !test.block && !node.subsequent)
  statements = node.statements
  DirectShop.require_shape(statements.is_a?(Prism::StatementsNode) && statements.body.size == 1)
  ret = statements.body.first
  DirectShop.require_shape(ret.is_a?(Prism::ReturnNode) && ret.arguments&.arguments&.size == 1)
  local = SplitFixture.read_local(ret.arguments.arguments.first)
  %(.branch #{SplitFixture.read_local(test.receiver)} [⟨"empty?", .none⟩] (.done #{local} [])\n    (#{rest}))
end

#: (String source, String signature) -> String
def extract(source, signature)
  # The split is local. Even an equivalent signature change is unexpected.
  DirectShop.require_shape(signature == SIGNATURE)
  member = RBS::Parser.parse_signature(signature).last.first.members.first
  DirectShop.require_shape(member.name == :normalize && member.overloads.first.method_type.to_s == "(String text) -> String")
  method = SplitFixture.definition(source, member.name, 1)
  *writes, result = method.body.body
  writes.reverse_each.reduce(".done #{SplitFixture.read_local(result)} []") do |rest, write|
    next early_return(write, rest) if write.is_a?(Prism::IfNode)
    DirectShop.require_shape(write.is_a?(Prism::LocalVariableWriteNode) && write.depth.zero?)
    rhs = write.value
    op = "[]"
    if rhs.is_a?(Prism::CallNode)
      DirectShop.require_shape(rhs.call_operator == "." && !rhs.arguments && !rhs.block && %i[strip upcase].include?(rhs.name))
      op = "[⟨#{Certificate.name(rhs.name.to_s)}, .none⟩]"
      rhs = rhs.receiver
    end
    ".assign #{Certificate.name(write.name.to_s)} #{SplitFixture.read_local(rhs)} #{op}\n    (#{rest})"
  end
end

#: (String source, String input) -> String
def observe(source, input)
  shop = Module.new
  shop.module_eval(source)
  shop::ProductCode.new.normalize(input)
end

# Record predicate effects even when the result is falsey or the call raises.
#: (String source, untyped answer) -> untyped
def probe(source, answer)
  log = []
  input = +" tea "
  stripped = input.strip
  input.define_singleton_method(:strip) { log << :strip; stripped }
  stripped.define_singleton_method(:empty?) do
    log << :empty?
    raise ArgumentError if answer == :raise
    answer
  end
  stripped.define_singleton_method(:upcase) { log << :upcase; super() }
  [observe(source, input), log]
rescue ArgumentError => error
  [error.class, log]
end

guard = ARGV.delete("--guard")
before, line, mod = guard ? [GUARDED, 5, "GuardShop"] : [SOURCE, 4, "SplitShop"]
source, signature = SplitFixture.split(before, SIGNATURE, line)
original = extract(before, SIGNATURE)
certificate = SplitSource.render(original, extract(source, signature), mod)
expected = if guard
             before.sub("parts = parts.upcase", "segments = parts.upcase").sub("    parts\n", "    segments\n")
           else
             before.sub("parts = parts.strip", "segments = parts.strip").sub("parts.upcase", "segments.upcase")
           end
abort "unexpected edit" unless source == expected
if ARGV == ["--certificate"]
  print certificate
  exit
end
abort "unknown option" unless ARGV.empty?
abort "stale #{mod}.lean" unless certificate == File.read(File.join(VerificationPaths::LEAN, "#{mod}.lean"))
DirectShop.replay(certificate, true)
[before, source].each do |ruby|
  abort "wrong result" unless observe(ruby, " tea ") == "TEA"
  next unless guard
  abort "wrong early return" unless observe(ruby, " ") == " "
  abort "wrong false path" unless probe(ruby, nil) == ["TEA", %i[strip empty? upcase]]
  abort "wrong truthy path" unless probe(ruby, 0) == [" tea ", %i[strip empty?]]
  abort "wrong exception" unless probe(ruby, :raise) == [ArgumentError, %i[strip empty?]]
end

if guard
  mutants = {
    source.sub("parts.empty?", "text.empty?") => [" ", ""],
    source.sub("return text", "return parts") => [" ", ""],
    source.sub("    segments\n", "    parts\n") => [" tea ", "tea"]
  }
  invalid = ["parts&.empty?", "parts.empty?(text)", "parts.empty? {}", "binding", "parts.strip"].map do |test|
    [source.sub("parts.empty?", test), signature]
  end
  invalid << [source.sub("return text", "return text.upcase"), signature]
  invalid << [source.sub("return text if parts.empty?", "if parts.empty?; return text; else; return parts; end"), signature]
else
  mutants = {
    source.sub("segments.upcase", "parts.upcase") => [" tea ", " TEA "],
    source.sub("    parts\n", "    segments\n") => [" tea ", "tea"],
    source.sub("segments.upcase", "segments.strip") => [" tea ", "tea"]
  }
  invalid = ["binding", "local_variables", "parts.binding", "parts&.strip", "parts.strip(1)", "parts.strip {}",
             "parts.strip if text", "parts.strip rescue parts"].map { [source.sub("parts.strip", _1), signature] }
  invalid << [source, signature.sub("String text", "untyped text")]
end
mutants.each do |mutant, (input, expected)|
  proof = SplitSource.render(original, extract(mutant, signature), mod)
  SplitFixture.reject_mutant(proof)
  abort "unexpected mutant result" unless observe(mutant, input) == expected && observe(source, input) != expected
end

invalid.each do |ruby, rbs|
  extract(ruby, rbs)
  abort "accepted unsupported input: #{ruby}\n#{rbs}"
rescue ArgumentError => error
  raise unless error.message == "unsupported shop fixture"
end
puts "Preserved #{mod}. Rejected #{mutants.size} changed programs and #{invalid.size} unsupported inputs."
