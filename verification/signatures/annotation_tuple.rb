# frozen_string_literal: true

require_relative "inline_parser"

module AnnotationTuple
  module_function

  OWNER = "::RBS::AST::Ruby::Members::MethodTypeAnnotation"
  ALIAS = "#{OWNER}::annotation_result"
  ERROR = "::RBS::AST::Ruby::CommentBlock::AnnotationSyntaxError"

  def name(type)
    return "nil" if type.is_a?(RBS::Types::Bases::Nil)
    raise unless (type.is_a?(RBS::Types::Alias) || type.is_a?(RBS::Types::ClassInstance)) && type.args.empty?
    type.name.to_s
  end

  def shape(type)
    raise unless type.is_a?(RBS::Types::Tuple) && type.types.size == 3
    first, middle, last = type.types
    raise unless middle.is_a?(RBS::Types::ClassInstance) && middle.name.to_s == "::Array" && middle.args.one?
    element = middle.args.first
    raise unless element.is_a?(RBS::Types::Union) && last.is_a?(RBS::Types::Union)
    [name(first), element.types.map { name(_1) }, last.types.map { name(_1) }]
  end

  def snapshot(dir)
    calls = Tydy::SteepCalls.check(dir.to_s)
    raise unless calls.signature_diagnostics.to_a.empty? && calls.untyped_paths.empty?
    env = calls.env
    binding = env.type_alias_decls[RBS::TypeName.parse(ALIAS)]&.decl&.type
    build = RBS::DefinitionBuilder.new(env: env).build_singleton(RBS::TypeName.parse(OWNER)).methods.fetch(:build)
    raise unless build.method_types.one?
    result = build.method_types.first.type.return_type
    observed = result.is_a?(RBS::Types::Alias) ? name(result) : shape(result)
    [binding && shape(binding), observed, calls.each_call.count, calls.diagnostics.to_a.sort_by(&:to_s)]
  end

  def example
    text = "#: () ->\ndef example #: (\nend\n"
    parse = Prism.parse(text)
    buffer = RBS::Buffer.new(name: "items.rb", content: text)
    leading, trailing = RBS::AST::Ruby::CommentBlock.build(buffer, parse.comments)
    node = parse.value.statements.body.fetch(0)
    first, middle, last = RBS::AST::Ruby::Members::MethodTypeAnnotation.build(leading, trailing, [], node)
    ["::#{first.class.name}", middle.map { "::#{_1.class.name}" }, "::#{last.class.name}"]
  end

  def observe_layout(text, parts)
    offset = 0
    result = parts.map do |part|
      length = part.bytesize
      slice = text.byteslice(offset, length)
      raise "invalid byte boundary" unless slice && slice.bytesize == length && slice.valid_encoding?
      offset += length
      slice
    end
    raise "unobserved suffix" unless offset == text.bytesize
    result
  end

  def layout(parts)
    header, declaration, gap, reference, tail = parts
    chunks = ->(text) { text.each_char.each_slice(96).map(&:join).to_json }
    "⟨#{chunks.call(header)}, #{declaration.to_json}, #{chunks.call(gap)}, #{reference.to_json}, #{chunks.call(tail)}⟩"
  end

  def experiment(dir)
    InlineParser.project(dir, "ast/ruby/members.rb")
    sig = dir.join("sig/ast/ruby/members.rbs")
    code = dir.join("lib/members.rb")
    before, ruby = sig.read, code.read
    raise unless Digest::SHA256.hexdigest(before) == "12cf2c05aaca6aebcf88eeb1126348adfb385b67858e240e318385e135b79a31"
    raise unless Digest::SHA256.hexdigest(ruby) == "449771005f6d1d29a7e846c464b16890cf41db73680c3f5dba35da09a76a906b"

    lines = before.lines
    start, finish = 63, 67
    first = lines.fetch(start)
    last = lines.fetch(finish)
    raise unless first.index("-> [") == 117 && last.strip == "]"
    header = lines.take(21).join
    gap = lines[21...start].join + first[0...120]
    selected = first[120..] + lines[(start + 1)...finish].join + last.chomp
    rest = last[last.chomp.size..] + lines.drop(finish + 1).join
    absent, original, count, diagnostics = snapshot(dir)
    raise unless absent.nil? && count.positive? &&
      original == [OWNER, ["::RBS::AST::Ruby::Annotations::leading_annotation", ERROR],
                   ["::RBS::AST::Ruby::Annotations::trailing_annotation", ERROR, "nil"]]
    constructor, members, trailing = original
    qualified = "[ #{constructor}, ::Array[#{members.join(" | ")}], #{trailing.join(" | ")} ]"
    declaration = "          type annotation_result = #{qualified}\n"
    original_bytes = [header, "", gap, selected, rest]
    extracted_bytes = [header, declaration, gap, "annotation_result", rest]
    final_bytes = [header, "", gap, "(#{qualified})", rest]

    InlineParser.write_alias_change(dir, "extract-type", "sig/ast/ruby/members.rbs:64:121", "annotation_result")
    intermediate = sig.read
    binding, extracted, calls, observed = snapshot(dir)
    raise unless binding == original && extracted == ALIAS && calls == count && observed == diagnostics
    InlineParser.write_alias_change(dir, "inline-type", ALIAS)
    after = sig.read
    missing, actual, calls, observed = snapshot(dir)
    raise unless missing.nil? && actual == original && calls == count && observed == diagnostics && code.read == ruby
    sample = example
    raise unless sample == [OWNER, [ERROR], ERROR]

    encode = lambda { |shape| "⟨#{shape.map(&:to_json).join(", ")}⟩" }
    mutant = [constructor, members - [ERROR], trailing]
    <<~LEAN
      import AliasTuple
      import SignatureBytes
      open AliasTuple SignatureBytes
      def name := #{ALIAS.to_json}
      def declaration : Shape := #{encode.call(binding)}
      def original : Return := .tuple #{encode.call(original)}
      def extracted : Return := .named #{extracted.to_json}
      def actualShape : Shape := #{encode.call(actual)}
      def actual : Return := .tuple actualShape
      def mutant : Shape := #{encode.call(mutant)}
      example (accepts : String → String → Prop) (values : String × List String × String) :
          (acceptsReturn (fun _ => none) accepts values original ↔
            acceptsReturn (fun n => if n = name then some declaration else none) accepts values extracted) ∧
          (acceptsReturn (fun _ => none) accepts values original ↔
            acceptsReturn (fun _ => none) accepts values actual) :=
        preserves name declaration original extracted actual (by decide) accepts values
      example : check name declaration original extracted (.tuple mutant) = false := by decide
      def sample : String × List String × String := (#{sample.map(&:to_json).join(", ")})
      example : permits actualShape (· = ·) sample ∧ ¬ permits mutant (· = ·) sample := by
        simp [permits, actualShape, mutant, sample]
      def source : Layout := #{layout(observe_layout(before, original_bytes))}
      def intermediate : Layout := #{layout(observe_layout(intermediate, extracted_bytes))}
      def output : Layout := #{layout(observe_layout(after, final_bytes))}
      def aliasDef := #{declaration.to_json}
      def aliasRef := "annotation_result"
      def expanded := #{"(#{qualified})".to_json}
      example : write (source.edits aliasDef aliasRef) 0 (bytes source.text) = bytes intermediate.text := by
        have ho : intermediate = { source with declaration := aliasDef, reference := aliasRef } := by decide +kernel
        rw [ho]
        exact Layout.write_stable source aliasDef aliasRef
      example : write (intermediate.edits "" expanded) 0 (bytes intermediate.text) = bytes output.text := by
        have ho : output = { intermediate with declaration := "", reference := expanded } := by decide +kernel
        rw [ho]
        exact Layout.write_stable intermediate "" expanded
    LEAN
  end
end

abort "usage: annotation_tuple.rb [--emit]" unless [[], ["--emit"]].include?(ARGV)
proof = Dir.mktmpdir { |dir| AnnotationTuple.experiment(Pathname(dir)) }
DirectShop.replay(proof, true)
puts ARGV.empty? ? "Preserved the three return positions and rejected an omitted error in the middle array." : proof
