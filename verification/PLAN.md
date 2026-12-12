# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** [The diff route proof](rename/CliDiff.lean)
connects both positional arguments to their keyword values and checks
the public handler for each selected format. A reassignment after the
guard changed the selected endpoint even when the new name was valid.

**Next action.** Verify a real round trip on the RBS 4.3.0 diff driver.
Extract `"run_#{format}"` to `handler` at line 57 and inline it again
using tydy in an isolated copy. Reuse the route evidence. Offer a
standalone proof file and replay against the exact original and edited
sources without loading either program.

**Exit test.** Compare both directions for every admitted format.
Require an exact round trip. Reject stale evidence and a changed
selector. Compare the normal and strict rename of the dynamically
selected `run_diff` handler. Keep tydy's existing CLI proof fields
separate from the independent Lean check.

**Then decide.** Identify the next real rewrite that can benefit from
source-bound evidence. Keep failures in diagnostic reporting separate
from behavioral claims about an edit.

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
