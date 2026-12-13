# frozen_string_literal: true

# Rebuild both proofs from data. This command never loads the probe or
# runs supplied Ruby or Lean, including when the proof bytes are stale.
require_relative "cli_selector"

module PrefixEvidence
  module_function

  SETUPS = %w[ordinary singleton prepended].freeze
  class Mismatch < StandardError; end
  class ProofFailure < StandardError; end

  def digest(bytes)
    Digest::SHA256.hexdigest(bytes)
  end

  def record(before, after, source, runs)
    JSON.generate(before: digest(before), after: digest(after), source_proof: digest(source), runs: runs) + "\n"
  end

  def sample(values)
    raise ArgumentError, "expected a five-field observation" unless values.is_a?(Array) && values.size == 5
    copied, owner, name, stable, original = values
    unless [copied, stable, original].all? { [true, false].include?(_1) } &&
           %w[hook string].include?(owner) && name == "::Foo"
      raise ArgumentError, "unexpected observation"
    end
    "⟨#{copied}, .#{owner}, #{name.dump}, #{stable}, #{original}⟩"
  end

  def render(source, raw, runs)
    raise ArgumentError, "expected all three setups" unless runs.is_a?(Hash) && runs.keys == SETUPS
    proof = source.dup.force_encoding(Encoding::UTF_8).sub("import CliConstructor", "import CliPrefix\nnamespace Source")
    proof << "end Source\n-- Recording SHA-256 #{digest(raw)}\nopen CliPrefix\n"
    SETUPS.each do |setup|
      pair = runs.fetch(setup)
      raise ArgumentError, "expected two runs per setup" unless pair.is_a?(Array) && pair.size == 2
      a, b = pair.map { sample(_1) }
      proof << <<~LEAN
        namespace #{setup.capitalize}
        def direct : Sample := #{a}
        def extracted : Sample := #{b}
        theorem consistent : check .#{setup} direct extracted = true := by decide
        example : direct.copied = true ∧ direct.stable = #{setup != "prepended"} := by decide
        example : check .#{setup} direct { extracted with originalReceiver := !extracted.originalReceiver } = false := by decide
        end #{setup.capitalize}
      LEAN
    end
    proof << <<~LEAN
      example : Singleton.direct.owner = .string ∧ first .singleton false = .hook := by decide
      example : check .prepended Ordinary.direct Prepended.extracted = false := by decide
      theorem changed : Prepended.direct.name = Prepended.extracted.name ∧
          Prepended.direct.originalReceiver ≠ Prepended.extracted.originalReceiver := by decide

      -- A model matching this successful run fails the universal constructor test.
      open Receiver CliConstructor
      theorem counterexample {V S E : Type}
          (m : Model V S E) (env : String → V) (s t : S) (lookup : S → V)
          (pureRead : PureLookup m lookup) (value : V)
          (success : eval m env s compute = (.ok value, t))
          (matchesRun : lookup s = lookup t ↔ Prepended.direct.stable = true) :
          ¬ ∀ ctor, observe m env s ctor Source.original =
            observe m env s ctor Source.edited := by
        unfold Source.original Source.edited
        rw [criterion_iff _ _ _ Prepended.consistent m env s t lookup pureRead value success matchesRun]
        exact changed.2

      theorem stability_refuted {V S E : Type}
          (m : Model V S E) (env : String → V) (s t : S) (lookup : S → V)
          (pureRead : PureLookup m lookup) (value : V)
          (success : eval m env s compute = (.ok value, t))
          (matchesRun : lookup s = lookup t ↔ Prepended.direct.stable = true) :
          ¬ Stable m env s lookup := by
        intro stable
        exact counterexample m env s t lookup pureRead value success matchesRun
          (Source.preserves m env s lookup pureRead stable)
    LEAN
    proof
  end

  def check(proof, path)
    raise Mismatch, "proof differs from regeneration" unless proof.b == File.binread(path)
    out, err, status = DirectShop.check_lean(proof)
    return if status.success?
    warn out, err
    raise ProofFailure, "Lean did not validate the generated proof"
  end

  def cli(paths)
    scope = "rbs_diff_constructor"
    raise ArgumentError, "expected before and after Ruby/RBS, edit proof, recording and run proof" unless paths.size == 7
    before, sig, after, next_sig = paths.first(4).map { File.binread(_1) }
    source, kind = CliSelector.render(before, sig, after, next_sig)
    raise ArgumentError, "expected the constructor edit" unless kind == scope
    check(source, paths[4])
    puts JSON.generate(CliSelector.verified(source, scope))
    $stdout.flush

    scope = "rbs_diff_observations"
    raw = File.binread(paths[5])
    data = JSON.parse(raw)
    unless data.is_a?(Hash) && record(before, after, source, data["runs"]).b == raw
      raise Mismatch, "expected a canonical recording for this exact edit and proof"
    end
    proof = render(source, raw, data["runs"])
    check(proof, paths[6])
    puts JSON.generate(scope: scope, status: "counterexample", setup: "prepended",
                       condition: "stable_receiver", before: "original", after: "replacement")
    3
  rescue Mismatch, ProofFailure, ArgumentError, JSON::ParserError, SystemCallError => e
    status = case e
             when Mismatch then "mismatch"
             when ProofFailure then "proof_failed"
             else "unsupported"
             end
    puts JSON.generate(scope: scope, status: status, reason: e.message)
    status == "unsupported" ? 2 : 1
  end
end

exit PrefixEvidence.cli(ARGV) if $PROGRAM_NAME == __FILE__
