# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** [The availability theorem](rename/Rename.lean)
protects positive and negative method probes under exact renames.
The shared planner and the shop certificate extractor now look for
observations inside `defined?` independently of executed calls.

**Next action.** Check the operand of `defined?` when a local or
parameter is substituted. A string literal replacing a local changes
the classification from local-variable to expression. With
`name = value` followed by `defined?(name)`, a checked inline-local
also suppressed the call to `value`.

**Exit test.** Compare the classification and the number of calls, with
a raising operation as a control for suppressed execution. Prevent unsafe
edits by both inline commands. Preserve at least the case of substituting
a plain local of the same classification, with an unchanged binding.

**Then decide.** Check other syntax-observing operations where it is
possible for the call inventory to omit a required reference. Separate
the guarantees about ordinary sends from the extra source evidence.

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
