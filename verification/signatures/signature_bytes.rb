# frozen_string_literal: true

# Observe complete RBS files. KEEP has no Ruby reads, so a missing
# declaration can escape a comparison of calls and diagnostics.
require_relative "../source/early_symbol"

module SignatureBytes
  module_function

  def edit(before, move)
    Dir.mktmpdir("constant") do |dir|
      root = Pathname(dir)
      %w[lib sig].each { root.join(_1).mkdir }
      root.join("Steepfile").write("target :lib do\n  signature 'sig'\n  check 'lib'\nend\n")
      root.join("lib/tea.rb").write("class Jam\nend\nclass Tea\n  NUM = 3\n  def value = NUM\nend\n")
      path = root.join("sig/tea.rbs")
      path.write(before)
      command = move ? %w[move-constant Tea::NUM Jam] : %w[inline-constant Tea::NUM]
      EarlySymbol.edit(root, *command)
      path.read
    end
  end

  def proof(comment, move, index)
    head = "# #{comment}\nclass Jam\n"
    middle = "end\nclass Tea\n  KEEP: Integer\n"
    cut = "  NUM: Integer\n"
    tail = "  def value: () -> Integer\nend\n"
    inserted = move ? "  NUM: ::Integer\n" : ""
    before = head + middle + cut + tail
    after = edit(before, move)
    abort "wrong bytes after edit" unless after == head + inserted + middle + tail

    # Reconstruct the old start-of-line calculation. The parser points
    # just after the two spaces. The editor searches a binary string.
    decl = RBS::Parser.parse_signature(before).last.last.members.fetch(1)
    loc = decl.location
    abort "unexpected RBS interval" unless loc.source == cut.strip && loc.start_pos == (head + middle).length + 2
    legacy_start = before.b.rindex("\n", loc.start_pos - 1) + 1
    legacy_end = before.b.index("\n", loc.end_pos - 1) + 1
    legacy = before.dup.b
    legacy[legacy_start...legacy_end] = ""
    legacy.insert(head.bytesize, inserted)
    legacy.force_encoding(Encoding::UTF_8)
    expected = (head + middle).bytesize
    abort "unexpected legacy interval" unless legacy_start == (comment.ascii_only? ? expected : head.bytesize + "end\nclass Tea\n".bytesize)

    abort "unexpected legacy output" unless legacy == (comment.ascii_only? ? after : after.sub("  KEEP: Integer\n", ""))

    <<~LEAN
      namespace Case#{index}
      def first := #{head.to_json}
      def middle := #{middle.to_json}
      def cut := #{cut.to_json}
      def rest := #{tail.to_json}
      def inserted := #{inserted.to_json}
      def input := #{before.to_json}
      def output := #{after.to_json}
      def legacy := #{legacy.to_json}
      example : legacy #{comment.ascii_only? ? '=' : '≠'} output := by decide
      theorem source : input = first ++ middle ++ cut ++ rest := by decide
      theorem observed : output = first ++ inserted ++ middle ++ rest := by decide
      example : offset input #{loc.start_pos} = #{expected + 2} := by decide
      example : offset input (first ++ middle).length #{comment.ascii_only? ? '=' : '≠'} #{legacy_start} := by decide
      theorem preserved :
          let pos := offset input first.length
          let removed := replace (bytes input) (offset input (first ++ middle).length)
            (offset input (first ++ middle ++ cut).length) ""
          replace removed pos pos inserted = bytes output := by
        rw [source, observed]
        exact SignatureBytes.move first middle cut rest inserted
      end Case#{index}
    LEAN
  end

  def run
    evidence = +"import SignatureBytes\nopen SignatureBytes\n"
    %w[ASCII 日本 🍀].product([false, true]).each_with_index do |(comment, move), i|
      evidence << proof(comment, move, i)
    end
    DirectShop.replay(evidence, true)
    evidence
  end
end

if $PROGRAM_NAME == __FILE__
  abort "usage: signature_bytes.rb [--emit]" unless [[], ["--emit"]].include?(ARGV)
  proof = SignatureBytes.run
  puts ARGV.empty? ? "Preserved six complete RBS outputs. Detected four shifted line starts." : proof
end
