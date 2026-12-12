# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** The [parser replay](rename/inline_parser.rb)
renames `module_context` under the existing handwritten RBS import.
It checks all six reference positions and their common union.
Preflight resolves affected external signatures from their original
spelling so an old resolved tree cannot hide wildcard capture.

**Next action.** Test renaming the target of a direct import that keeps
a separate local key, such as `use Box::state as saved`. The planner
currently refuses this form even when retaining `saved` would
preserve every reference.

**Exit test.** Compare both the import's target and its local key.
Include a later wildcard, an overridden import and a read-only source
that cannot be rewritten. Check the complete signature edits and
verify that unqualified users of `saved` keep their intended binding.

**Then decide.** Distinguish an explicitly stable local name from a
direct import whose short name would also move.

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
