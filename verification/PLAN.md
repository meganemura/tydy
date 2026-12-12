# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** [The copy proof](rename/LocalDispatch.lean)
connects forward execution to the backward search for the value of
a local. Both commands distinguish a saved target from a later write
to the source variable. Mutable strings and conditional copies remain
outside the supported fragment.

**Next action.** Measure the scope of these reflection checks on
tydy and the installed RBS and Steep gems. Preliminary inspection
found only symbol arguments in the sampled tydy sources but several
dynamic names in RBS. Use the pinned public gems as read-only inputs.

**Exit test.** Report the exact corpus and counts by operation,
argument form and available evidence. Include unresolved calls and
standard reflection assumptions. Distinguish a recognized name from
a proved behavior. Verify the measurements against representative
source positions and guard the experiment against version drift.

**Then decide.** Choose a real example with a measurable gain.
Avoid broadening the model without evidence that a useful new case
would become checkable.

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
