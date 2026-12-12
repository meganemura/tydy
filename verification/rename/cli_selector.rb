# frozen_string_literal: true

# Bind the Lean proof to the two source pairs. Only regenerated evidence
# reaches Lean. No supplied file is loaded as Ruby or as a Lean program.
require_relative "cli_diff"

module CliSelector
  module_function

  SITE = 'public_send("run_#{format}", diff)'
  LITERAL = '"run_#{format}"'

  #: (String original, String code) -> String
  def form(original, code)
    return ".direct" if code == original
    left, site, right = original.partition(SITE)
    unless !site.empty? && code.start_with?(left) && code.end_with?(right)
      raise ArgumentError, "unexpected edit outside the public_send"
    end
    replacement = code.delete_prefix(left).delete_suffix(right)
    match = replacement.match(/\A([a-z_][a-zA-Z_0-9]*) = /)
    name = match && match[1]
    unless name && !original.match?(/\b#{Regexp.escape(name)}\b/) &&
           replacement == "#{name} = #{LITERAL}\n        public_send(#{name}, diff)"
      raise ArgumentError, "expected one fresh local and an unchanged selector and payload"
    end

    # Check that Ruby actually treats both sites as the same binding.
    tree = Prism.parse(code)
    writes = tree.value.breadth_first_search_all { _1.is_a?(Prism::LocalVariableWriteNode) && _1.name.to_s == name }
    reads = tree.value.breadth_first_search_all { _1.is_a?(Prism::LocalVariableReadNode) && _1.name.to_s == name }
    unless tree.success? && writes.one? && reads.one? && writes.first.depth.zero? && reads.first.depth.zero? &&
           writes.first.value.slice == LITERAL
      raise ArgumentError, "the inserted name is not a direct local binding"
    end
    ".saved #{Certificate.name(writes.first.name.to_s)} #{Certificate.name(reads.first.name.to_s)}"
  end

  #: (String before, String before_sig, String after, String after_sig) -> String
  def render(before, before_sig, after, after_sig)
    root, source, contracts, original, keys, outputs = diff_files
    sig = root.join("sig/cli/diff.rbs").binread
    raise ArgumentError, "expected the pinned, unchanged driver signature" unless before_sig == sig && after_sig == sig
    forms = [before, after].map { form(original.b, _1) }
    raise ArgumentError, "one side must be the original driver" unless forms.count(".direct") == 1
    base = diff_proof(source, contracts, original, keys, outputs).sub("import CliDiff", "import CliSelector")
    base + <<~LEAN
      -- Regenerate from the original and edited files to check these digests.
      -- Before Ruby SHA-256 #{Digest::SHA256.hexdigest(before)}
      -- After Ruby SHA-256 #{Digest::SHA256.hexdigest(after)}
      -- Shared RBS SHA-256 #{Digest::SHA256.hexdigest(sig)}
      open CliSelector
      def original : Form := #{forms.first}
      def edited : Form := #{forms.last}
      theorem preserves {V S E : Type} (model : Receiver.Model V S E) (env : String → V)
          (state : S) (format : String) (allowed : format ∈ route.formats) :
          candidates route format ≠ [] ∧
          observe model env state (selected route format) original = observe model env state format edited :=
        roundtrip cli route route_checked original edited (by simp [original, Valid])
          (by simp [edited, Valid]) model env state format allowed
    LEAN
  end

  #: (Array[String] argv) -> Integer
  def cli(argv)
    mode, *paths = argv
    verify = mode == "verify"
    unless (verify && paths.size == 5) || (mode == "issue" && paths.size == 4)
      raise ArgumentError, "usage: issue|verify BEFORE.rb BEFORE.rbs AFTER.rb AFTER.rbs [PROOF.lean]"
    end
    proof = render(*paths.first(4).map { File.binread(_1) })
    if verify && File.binread(paths.last) != proof.b
      warn JSON.generate(status: "mismatch", reason: "proof differs from regeneration")
      return 1
    end
    DirectShop.replay(proof, true)
    if verify
      puts JSON.generate(status: "verified", scope: "rbs_diff_selector", sha256: Digest::SHA256.hexdigest(proof))
    else
      $stdout.write(proof)
    end
    0
  rescue ArgumentError, SystemCallError => e
    warn JSON.generate(status: "unsupported", reason: e.message)
    2
  end
end

exit CliSelector.cli(ARGV) if $PROGRAM_NAME == __FILE__
