# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**Do first.** Check whether the inputs to the dispatch theorem are true for
a supplied call. A matching owner on one run can hide an occupied destination
or an unrelated change to the method table. Extend the development checker
with a separate, opt-in validation of freshness, exact table edits and
the spelling at the call site. Treat method enumeration order as irrelevant.

**Exit test.** Prove acceptance implies preservation of declaration origin.
Pass an actual shop rename. Reject a corrupted table even when the old
dispatch check passes. Run the refusal and dispatch regressions unchanged.

**Decision after the test.** If the stronger validator can distinguish
a bad edit, next vary the evidence it receives. Start with a Ruby method
omitted from RBS. If even a correct edit fails, repair the representation
of method tables before testing extraction. Defer modules while the
single-inheritance evidence is incomplete.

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
