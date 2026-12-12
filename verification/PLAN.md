# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** [The nested-call proof](rename/LineOf.lean)
preserves the state and first exception for a real library edit with
one immediate read. The real inline planner also permits duplicating a
mutable string literal. Appending to that string and then returning it
changed the result even though the edit passed Steep's recheck.

**Next action.** Model allocation and aliasing. Show what goes wrong
when two uses of one local become two evaluations of a string literal.
Compare the model with CRuby and the real CLI before and after a guard.

**Exit test.** A mutation must be visible through the original alias.
Prove a concrete difference in the result or object identity after
duplication. Check that the guarded planner leaves the files unchanged.
Include one syntactic read evaluated twice and a safe immediate-use
control. Rerun the previous proofs and the repository example.

**Then decide.** Examine which other purportedly inert expressions can
change when evaluated again or later. Require a concrete counterexample
or a checkable stability condition before adjusting the boundary.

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
