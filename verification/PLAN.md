# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** [The probe theorem](rename/Receiver.lean)
separates availability from the classification returned on success.
Both constant commands now refuse replacements under `defined?`.
The existing name check already protects a probe for a missing constant.

**Next action.** Check private reader introduction by `encapsulate`.
At `a31cb9f`, rewriting `defined?(@title)` to `defined?(title)`
reported method even before the instance variable was assigned.
Introducing that reader also changed an existing `defined?(title)`
elsewhere from nil to method. Both edits passed Steep.

**Exit test.** Compare missing, assigned and nil-valued variables.
Check the newly available private reader separately from replacing
an operand. Preserve ordinary reads and unrelated probes. Verify that
refusing an unsafe edit leaves Ruby and RBS untouched.

**Then decide.** Check whether other commands that introduce a method
also change existing availability observations.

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
