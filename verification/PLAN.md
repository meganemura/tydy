# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** [The allocation proof](rename/Allocation.lean)
and three CRuby examples show how a string literal can change identity
when inlined at repeated reads. The planner now refuses those mutable
literal edits while accepting an immediate use and a frozen control.

**Next action.** Check whether a constant path classified as inert can
contain a parent expression with effects. Compare a static class
reference with a computed parent. Track both the number of evaluations
and the returned value. Keep the source examples small and typed.

**Exit test.** Run the real planner, inspect whether Steep accepts
the edit and compare both executions. If the computation can be
duplicated, express the failure with the existing state model and
test any resulting guard against a static path control.

**Then decide.** Distinguish a parent with observable evaluation from
a plain constant lookup whose stability relies on class loading or
redefinition. Record those assumptions before changing any wider rule.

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
