# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** [Moving a string constant](rename/ConstantMove.lean)
now preserves its descriptor and shared reads in the post-load model.
The planner checks the proposed Ruby. Four unsafe moves were refused.
The load order remains an assumption.

**Next action.** Follow the evaluation of argument expressions across
reorder, drop and inline. A constant path can call a method to compute
its parent. Observe a state change and an exception from that call.

**Exit test.** Reproduce swapped effects, a changed prefix before an
exception, a missing exception and a repeated parent via real CLI
edits. Compare CRuby logs and results. Check what the Lean model must
preserve, refuse unsafe edits without writes and retain safe controls.

**Then decide.** Use the failures to identify which expression checks
can be shared and which depend on argument order or multiplicity.
Revisit loading assumptions separately.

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
