# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** [Independent replay](rename/verify_prefix.rb)
links the actual edit to the six recorded runs. It reports a
conditional theorem and a concrete violation of one assumption
separately. While checking the next receiver extraction we found
a real change in exception behavior under safe navigation.

**Next action.** Correct the shared evaluation-order check for
`extract-local` and `inline-local` on `&.`. A receiver runs first,
but its arguments can be skipped. Expose this distinction in the
model and both product commands.

**Exit test.** Reproduce the written changes in both directions for
a raising argument and a nil receiver. Require refusal without writes
after the fix. Keep a receiver extraction and its inverse working.
Compare nil and non-nil outcomes and check effects and exceptions.

**Then decide.** Return to the indexed `cache[context] ||= {}` in
the real RBS type name resolver. Only recognize its receiver when
the surrounding expression preserves the first, single evaluation.

## Route to stronger guarantees

1. Connect the theorem to edits. Validate one call path, then reconstruct
   all supported paths and call sites independently from Ruby and RBS.
   Deliberately remove a path. Require an incomplete-evidence result.
2. Account for behavior. Define a small Ruby fragment and its observations
   (return value, exception and effects). Reject name observation or
   unmodelled dispatch. Prove preservation for that fragment and compare
   before and after executions with CRuby. Dispatch alone cannot do this.
3. Expand one feature at a time. Model include, prepend and super separately.
   Keep traces of shadowing and failed lookups. Only add a feature when
   the validator also checks its assumptions on edited programs.
4. Integrate in stages. Run a development check in CI before offering any
   user-facing certificate. Check that a planted bad edit fails. Require a
   separate preservation claim before extending to another refactoring.

## Working agreement

Each iteration starts with one falsifiable claim and a way to break it.
Run a real transformation plus a counterexample. Before expanding scope,
replace the current decision with what changed, which work moves first,
which work waits and the next exit test. Record the reasoning in Git.
Keep fixtures and measurements in [the rename log](rename/PLAN.md).
