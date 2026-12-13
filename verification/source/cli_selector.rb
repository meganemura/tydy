# frozen_string_literal: true

# Bind the Lean proof to the two source pairs. Only regenerated evidence
# reaches Lean. No supplied file is loaded as Ruby or as a Lean program.
require_relative "cli_diff"

module CliSelector
  module_function

  SITE = 'public_send("run_#{format}", diff)'
  LITERAL = '"run_#{format}"'

  COMPUTE = "TypeName.parse(type_name).absolute!"
  NEW = "diff = RBS::Diff.new(\n          type_name: #{COMPUTE},"

  #: (String original, String code) -> [String, String]
  def form(original, code)
    site, literal = [[SITE, LITERAL], [NEW, COMPUTE]].find do |region, _|
      left, match, right = original.partition(region)
      !match.empty? && code.start_with?(left) && code.end_with?(right)
    end
    raise ArgumentError, "unexpected edit outside a supported argument" unless site
    left, _, right = original.partition(site)
    replacement = code.delete_prefix(left).delete_suffix(right)
    match = replacement.match(/\A([a-z_][a-zA-Z_0-9]*) = /)
    name = match && match[1]
    unless name && !original.match?(/\b#{Regexp.escape(name)}\b/) &&
           replacement == "#{name} = #{literal}\n        #{site.sub(literal, name)}"
      raise ArgumentError, "expected one fresh local and unchanged arguments"
    end

    # Check that Ruby actually treats both sites as the same binding.
    tree = Prism.parse(code)
    writes = tree.value.breadth_first_search_all { _1.is_a?(Prism::LocalVariableWriteNode) && _1.name.to_s == name }
    reads = tree.value.breadth_first_search_all { _1.is_a?(Prism::LocalVariableReadNode) && _1.name.to_s == name }
    unless tree.success? && writes.one? && reads.one? && writes.first.depth.zero? && reads.first.depth.zero? &&
           writes.first.value.slice == literal
      raise ArgumentError, "the inserted name is not a direct local binding"
    end
    [site, ".saved #{Certificate.name(writes.first.name.to_s)} #{Certificate.name(reads.first.name.to_s)}"]
  end

  #: (String before, String before_sig, String after, String after_sig) -> [String, String]
  def render(before, before_sig, after, after_sig)
    root, source, contracts, original, keys, outputs = diff_files
    sig = root.join("sig/cli/diff.rbs").binread
    raise ArgumentError, "expected the pinned, unchanged driver signature" unless before_sig == sig && after_sig == sig
    pair = [before, after]
    raise ArgumentError, "one side must be the original driver" unless pair.count(original.b) == 1
    site, saved = form(original.b, pair.find { _1 != original.b })
    forms = pair.map { _1 == original.b ? ".direct" : saved }
    model = site == SITE ? "CliSelector" : "CliConstructor"
    proof = diff_proof(source, contracts, original, keys, outputs).sub("import CliDiff", "import #{model}")
    proof << <<~LEAN
      -- Regenerate from the original and edited files to check these digests.
      -- Before Ruby SHA-256 #{Digest::SHA256.hexdigest(before)}
      -- After Ruby SHA-256 #{Digest::SHA256.hexdigest(after)}
      -- Shared RBS SHA-256 #{Digest::SHA256.hexdigest(sig)}
      open CliSelector
      def original : Form := #{forms.first}
      def edited : Form := #{forms.last}
    LEAN
    if site == NEW
      proof << <<~LEAN
        -- Conditional on a pure lookup, stable across a successful type name computation.
        theorem preserves {V S E : Type} (model : Receiver.Model V S E) (env : String → V)
            (state : S) (lookup : S → V) (pureRead : CliConstructor.PureLookup model lookup)
            (stable : CliConstructor.Stable model env state lookup)
            (ctor : CliConstructor.Constructor V S E) :
            CliConstructor.observe model env state ctor original =
            CliConstructor.observe model env state ctor edited :=
          CliConstructor.preserves model env state lookup pureRead stable original edited
            (by simp [original, CliConstructor.Valid])
            (by simp [edited, CliConstructor.Valid]) ctor
      LEAN
      return [proof, "rbs_diff_constructor"]
    end
    proof << <<~LEAN
      theorem preserves {V S E : Type} (model : Receiver.Model V S E) (env : String → V)
          (state : S) (format : String) (allowed : format ∈ route.formats) :
          candidates route format ≠ [] ∧
          observe model env state (selected route format) original = observe model env state format edited :=
        roundtrip cli route route_checked original edited (by simp [original, Valid])
          (by simp [edited, Valid]) model env state format allowed
    LEAN
    [proof, "rbs_diff_selector"]
  end

  def verified(proof, scope)
    result = { status: "verified", scope: scope, sha256: Digest::SHA256.hexdigest(proof) }
    if scope == "rbs_diff_constructor"
      result[:assumptions] = ["RBS::Diff lookup is pure and total", "the type name computation preserves its target on success"]
    end
    result
  end

  #: (Array[String] argv) -> Integer
  def cli(argv)
    mode, *paths = argv
    verify = mode == "verify"
    unless (verify && paths.size == 5) || (mode == "issue" && paths.size == 4)
      raise ArgumentError, "usage: issue|verify BEFORE.rb BEFORE.rbs AFTER.rb AFTER.rbs [PROOF.lean]"
    end
    proof, scope = render(*paths.first(4).map { File.binread(_1) })
    if verify && File.binread(paths.last) != proof.b
      warn JSON.generate(status: "mismatch", reason: "proof differs from regeneration")
      return 1
    end
    DirectShop.replay(proof, true)
    if verify
      puts JSON.generate(verified(proof, scope))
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
