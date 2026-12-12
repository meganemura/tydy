# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** [The diagnostic check](rename/DiagnosticRange.lean)
now follows an extracted location key into Steep's missing namespace
diagnostic. The expected message alone missed four wrong ranges.

**Next action.** Fix the checked deletion of an unrelated declaration
when `inline-constant` removes RBS lines after a multibyte prefix.
The RBS parser counts Unicode scalar values. The file editor uses
bytes. Check other operations sharing that removal path.

**Exit test.** Keep an adjacent constant declaration byte-for-byte
in the real CLI output for ASCII, Japanese and supplementary text.
Show how to compute the correct byte interval and include the
previously accepted deletion as a negative control.

**Then decide.** Look for remaining raw character offsets passed to
byte edits. Keep Steep's language server UTF-16 position convention
as a separate experiment.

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
