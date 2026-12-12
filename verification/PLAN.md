# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** The [file verifier](rename/check_split.rb) checks a
proposed split without executing supplied Ruby. It accepted the real
catalog edit and an independent class. When the binding comparison
fails, a second Lean proof distinguishes a counterexample from a tool
failure. Only a narrow fragment has been exercised.

**Next action.** Measure coverage on actual repository code. Identify
methods with repeated local assignments, then classify the first
unsupported assumption for each candidate. Keep the scan read-only.
Separate the enclosing file restrictions from the expression grammar
and from the evidence required by a real split.

**Exit test.** Produce repeatable counts for the library and the shop.
Cross-check the catalog method against the disk verifier. Report at
least one concrete missed method and the exact missing evidence.
Rerun existing checks before proposing a wider fragment.

**Then decide.** Choose the smallest extension that admits a real
candidate. If the first barrier hides a deeper unsupported construct,
measure that second barrier before changing the validator.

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
