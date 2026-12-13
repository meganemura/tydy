# frozen_string_literal: true

# Verify a one-use local inline, optionally preceded by removing its String assertion.
require_relative "check_split"

module CheckInline
  module_function

  #: (Symbol param, Array[String] terms, ?reject: bool) -> String
  def render(param, terms, reject: false)
    parameter = SplitSource.local(param)
    proposition = "InlineLocal.check #{parameter} original prepared rewritten"
    header = <<~LEAN
      import InlineLocal

      namespace InlineProof
      open SplitLocal

      def original : Code :=
        #{terms[0]}
      def prepared : Code :=
        #{terms[1]}
      def rewritten : Code :=
        #{terms[2]}

    LEAN
    if reject
      return header + "theorem rejected : #{proposition} = false := by decide\n\nend InlineProof\n"
    end
    header + <<~LEAN
      theorem accepted : #{proposition} = true := by decide

      theorem preserves {V S E : Type} (send : Send V S E) (truthy : V → Bool) (input : V) (s : S) :
          ∃ outcome, run send truthy [(#{parameter}, input)] s original = some outcome ∧
            run send truthy [(#{parameter}, input)] s prepared = some outcome ∧
            run send truthy [(#{parameter}, input)] s rewritten = some outcome :=
        InlineLocal.validated send truthy #{parameter} input s original prepared rewritten accepted

      end InlineProof
    LEAN
  end

  #: (Array[String] args) -> untyped
  def check(args)
    labels = %w[before.rb before.rbs after.rb after.rbs]
    labels.insert(2, "prepared.rb", "prepared.rbs") if args.size == 7
    target, files, header = CheckSplit.inputs(args, labels, "check_inline.rb")
    klass, name = target.split("#")
    stages = files.each_slice(2).to_a
    raise CheckSplit::Failed, "RBS changed during inline" unless stages.map(&:last).uniq.one?
    before, prepared, after = stages.first.first, stages[-2].first, stages.last.first
    original, first = CheckSplit.definition(before, klass, name, assertion: stages.size == 3)
    if stages.size == 3
      write = original.body.body.first
      offset = write.location.end_offset
      assertion = " #: String"
      unless write.is_a?(Prism::LocalVariableWriteNode) && before[offset, assertion.size] == assertion &&
             before[0...offset] + before[(offset + assertion.size)..] == prepared
        raise CheckSplit::Failed, "remove only the trailing String assertion from the first assignment"
      end
    end
    left, middle = CheckSplit.definition(prepared, klass, name)
    right, last = CheckSplit.definition(after, klass, name)
    CheckSplit.same_context(prepared, after, left, right)
    param = left.parameters.requireds.first.name
    CheckSplit.signature(files[1], klass, name, param)
    terms = [first, middle, last]
    proof = header + render(param, terms)
    CheckSplit.prove(proof, "expected a fresh local, one immediate read and the same calls in order") do
      render(param, terms, reject: true)
    end
    [{ status: "verified", target: target, line: left.body.location.start_line, stages: stages.size }, proof]
  end
end

CheckSplit.main { CheckInline.check(_1) } if $PROGRAM_NAME == __FILE__
