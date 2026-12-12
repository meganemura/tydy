# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** Applying [the operand theorem](rename/Receiver.lean)
in reverse exposed a new call and even a new exception on extraction.
The planner now checks the operand and still permits moving a whole
probe to a fresh local before returning it.

**Next action.** Preserve what `defined?` reports for constants.
Extracting a frozen string to `LABEL` changed expression to constant.
Inlining the constant changed constant back to expression. Both writes
passed Steep at `f642326`.

**Exit test.** Check both directions with CRuby and the real commands.
Include a qualified constant and a safe edit outside a probe. Verify
unchanged Ruby and RBS on refusal. Characterize the direct constant
case independently of whether constant lookup succeeds.

**Then decide.** Test name introduction. Defining a new constant could
change an existing availability check elsewhere in the program.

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
