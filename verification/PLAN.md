# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** The reader now refuses ambiguous certificates.
Integer returns are proved for a decoded batch. The current test
uses the original RBS inventory and a transient request. A person
reviewing this particular change still has to trust the test driver
for the rewritten signatures and the concrete proof inputs.

**Next action.** Make the small actual rename independently replayable.
Check the rewritten RBS. Reconstruct the proof inputs on a fresh rename
and run the Lean kernel on a concrete instance of the return theorem.

**Exit test.** A stale signature or a stale certificate must fail.
Changing a body from 100 to 0 must fail to establish the same theorem.
Replay without invoking the refactoring engine after generation.

**Then decide.** Once the example is reproducible, move to argument
forwarding. Keep evaluation order as a separate observable even if the
returned integer is unchanged.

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
