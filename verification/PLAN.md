# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** [The local dispatch proof](rename/LocalDispatch.lean)
covers conditional writes and distinguishes preserved, changed and
unresolved lookups. Both commands keep the earlier name reachable
when the latest assignment can be skipped.

**Next action.** Follow a copied symbol through a later reassignment.
Saving `key` in `saved`, changing `key` and calling `send(saved)` still
produces an unresolved-name refusal. The original value matters even
when the final value of `key` is statically known.

**Exit test.** Distinguish a saved target from an unrelated saved name
under both commands. Verify the local values at the send with CRuby
and connect the proof to the actual assignment positions. Keep
unsupported aliases and writes explicit, including mutable strings.

**Then decide.** Measure how often the current checks have sufficient
evidence on real repository examples before expanding the fragment.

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
