# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** The [catalog certificate](rename/Catalog.lean)
checks an actual ProductCode split. A swapped pop and last returned
the expected string on one input, but the trace changed. The checker
caught it. The proof now covers chained sends with literal arguments
and calls whose result is discarded. It still takes a fixed fixture.

**Next action.** Check before and after Ruby and RBS files supplied on
disk. Parse them without loading or executing the input program. Reuse
the catalog translation and Lean theorem. Explain unsupported evidence
separately from a failed comparison. Keep this an opt-in experiment.

**Exit test.** Check a real split and an independent example with
different class, method and local names. Regenerate a replayable proof
from the files. Reject stale reads and changes outside the method.
Keep an untrusted file containing executable Ruby inert, and reject
unsupported constructs without emitting a successful verdict.

**Then decide.** Measure which unsupported forms occur in real code.
If any input can bypass the extraction checks, repair that boundary
before expanding the method fragment or integrating with the CLI.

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
