# frozen_string_literal: true

# Keep the Ruby file and the RBS class ownership checks separate.
# Opening a class twice can also make its two removal ranges overlap.
require_relative "../source/reader_metadata"

module DeleteClass
  module_function

  def edit(before)
    Dir.mktmpdir("removal") do |dir|
      root = Pathname(dir)
      %w[lib sig].each { root.join(_1).mkdir }
      root.join("Steepfile").write("target :lib do\n  signature 'sig'\n  check 'lib'\nend\n")
      ruby = root.join("lib/items.rb")
      ruby.write("class Gone\nend\nclass Kept\nend\n")
      path = root.join("sig/items.rbs")
      path.write(before)
      EarlySymbol.edit(root, "delete-class", "Gone")
      abort "unexpected Ruby output" unless ruby.read == "class Kept\nend\n"
      path.read
    end
  end

  def members(text)
    declarations = RBS::Parser.parse_signature(text).last
    rows = declarations.map do |decl|
      abort "unexpected declaration" unless decl.is_a?(RBS::AST::Declarations::Class) && decl.members.empty?
      [decl.name.to_s, ReaderMetadata.tags(decl)]
    end
    ReaderMetadata.members(rows)
  end

  def scenario(index, before, expected, stale, reopening: false)
    after = edit(before)
    abort "unexpected signature" unless after == expected
    evidence = <<~LEAN
      namespace Case#{index}
      def original : List Member := #{members(before)}
      def edited : List Member := #{members(after)}
      def wrong : List Member := #{members(stale)}
      theorem ok : edited = others "Gone" original := by decide
      theorem retained (name : String) :
          selected name edited = if name = "Gone" then [] else selected name original :=
        remaining "Gone" original edited ok name
      example : selected "Kept" wrong ≠ selected "Kept" original := by decide
    LEAN
    evidence << if reopening
      <<~LEAN
        def opening := "class Gone\\nend\\n"
        def gap := "\\n"
        def survivor := #{after.to_json}
        def input := #{before.to_json}
        theorem source : input = opening ++ (gap ++ opening) ++ survivor := by decide
        theorem once :
            replace (bytes input) 0 (max (bytes (opening ++ gap)).length
              (bytes (opening ++ (gap ++ opening))).length) "" = bytes survivor := by
          rw [source]
          exact merged opening gap opening survivor
        theorem twice :
            let right := replace (bytes input) (offset input opening.length)
              (offset input (opening ++ (gap ++ opening)).length) ""
            replace right 0 (bytes (opening ++ gap)).length "" = bytes #{stale.to_json} := by
          rw [source]
          exact (duplicate opening gap opening survivor).trans (by decide)
      LEAN
    else
      <<~LEAN
        example : ConstantMetadata.check "Gone" none original edited = true := by decide
        example : ConstantMetadata.check "Gone" none original wrong = false := by decide
      LEAN
    end
    evidence << "end Case#{index}\n"
  end

  def run
    evidence = +"import DeleteClass\nopen ReaderMetadata DeleteClass SignatureBytes\n"
    kept = "class Kept\nend\n"
    gone = "class Gone\nend\n"
    %w[Doc 日本 🍀].each_with_index do |comment, i|
      tags = "# #{comment}\n%a{gone}\n"
      evidence << scenario(i, tags + gone + kept, kept, tags + kept)
    end
    survivor = "## Keep\n" + kept
    evidence << scenario(3, gone + "\n" + gone + survivor, survivor, survivor[1..], reopening: true)
    DirectShop.replay(evidence, true)
    evidence
  end
end

abort "usage: delete_class.rb [--emit]" unless [[], ["--emit"]].include?(ARGV)
proof = DeleteClass.run
puts ARGV.empty? ? "Checked four class removals, three annotation leaks and one overlapping deletion." : proof
