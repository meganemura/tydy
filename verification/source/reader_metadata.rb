# frozen_string_literal: true

# Compare the metadata RBS attaches to each method after a real
# encapsulation and after moving only the insertion point.
require_relative "early_symbol"

module ReaderMetadata
  module_function

  VALUE = "  def value: () -> String?\n"
  READER = "  private def title: () -> ::String?\n"
  FOOTER = "  # End of public declarations\nend # Tea\n"

  def edit(before)
    Dir.mktmpdir("reader") do |dir|
      root = Pathname(dir)
      %w[lib sig].each { root.join(_1).mkdir }
      root.join("Steepfile").write("target :lib do\n  signature 'sig'\n  check 'lib'\nend\n")
      root.join("lib/tea.rb").write("class Tea\n  def value = @title\nend\n")
      path = root.join("sig/tea.rbs")
      path.write(before)
      EarlySymbol.edit(root, "encapsulate", "Tea", "@title")
      path.read
    end
  end

  def parse(text)
    declarations = RBS::Parser.parse_signature(text).last
    decl = declarations.fetch(0)
    abort "unexpected class" unless declarations.one? && decl.name.to_s == "Tea"
    decl.members.grep(RBS::AST::Members::MethodDefinition).map do |member|
      abort "unexpected method" unless member.kind == :instance
      [member.name, tags(member)]
    end
  end

  def tags(member)
    tags = member.annotations.map { |tag| "annotation #{tag.string}" }
    tags.unshift("comment #{member.comment.string}") if member.comment
    tags
  end

  def members(xs)
    "[" + xs.map { |name, tags| "⟨#{name.to_json}, #{tags.to_json}⟩" }.join(", ") + "]"
  end

  # Describe the mutation as an insertion while metadata is pending.
  # Replaying the proof checks this interpretation against both ASTs.
  def misplaced(label, text)
    actual = parse(text)
    at = actual.index { |name, _| name == :title }
    abort "missing reader" unless at
    prior = actual.take(at)
    pending = actual.fetch(at).last
    rest = actual.drop(at + 1)
    <<~LEAN
      namespace #{label}
      def prior : List Member := #{members(prior)}
      def rest : List Member := #{members(rest)}
      def pending : List String := #{pending.to_json}
      def observed : List Member := #{members(actual)}
      theorem rejected : ¬ check "title" original observed = true := by
        have left : original = prior ++ attach pending rest := by decide
        have right : observed = prior ++ ⟨"title", pending⟩ :: rest := by decide
        rw [left, right, pending_iff]
        · decide
        · simp [prior, rest]
      end #{label}
    LEAN
  end

  def proof(comment, i)
    first = "# #{comment}\nclass Tea\n  @title: String?\n  # Public value\n  %a{ticket}\n  %a{label}\n"
    before = first + VALUE + FOOTER
    after = edit(before)
    abort "misplaced reader" unless after == first + VALUE + READER + FOOTER
    <<~LEAN
      namespace Case#{i}
      def original : List Member := #{members(parse(before))}
      def edited : List Member := #{members(parse(after))}
      theorem accepted : check "title" original edited = true := by decide
      theorem kept (name : String) (h : name ≠ "title") :
          selected name edited = selected name original :=
        unchanged "title" name original edited accepted h
      #{misplaced("StealTags", first + READER + VALUE + FOOTER)}
      #{misplaced("StealComment", before.sub("end # Tea", READER + "end # Tea"))}
      end Case#{i}
    LEAN
  end

  def run
    evidence = +"import ReaderMetadata\nopen ReaderMetadata\n"
    %w[ASCII 日本 🍀].each_with_index { |comment, i| evidence << proof(comment, i) }
    DirectShop.replay(evidence, true)
    evidence
  end
end

if $PROGRAM_NAME == __FILE__
  abort "usage: reader_metadata.rb [--emit]" unless [[], ["--emit"]].include?(ARGV)
  proof = ReaderMetadata.run
  puts ARGV.empty? ? "Checked three reader insertions. Rejected six changes of annotation or comment owner." : proof
end
