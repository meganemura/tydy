# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** The [split-local certificate](rename/SplitShop.lean)
uses the same reaching assignments on both sides to prove equality of
results, exceptions and state for arbitrary shared call semantics.
The test catches stale reads even when all the values have type String.
Only straight-line methods are covered. The original ProductCode fixture
also has an early return and a conditional mutation.

**Next action.** Cover an early return. Start with a predicate on the
latest assignment followed by a return of a local on the true path.
On the other path, split a later assignment. Preserve predicate calls
and their effects even when the return is not taken.

**Exit test.** Run a real split with examples for both paths. Change
only the predicate receiver or only the local returned on one branch.
Either edit must fail validation. Check an exceptional predicate as well.
Rerun all prior certificates with `sh verification/check.sh`.

**Then decide.** If this works, test the conditional mutation in the
catalog example. If a guard can change truthiness through a different
dispatch, fix the semantics of the guard first.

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
