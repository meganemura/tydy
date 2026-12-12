# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** [The driver probe](rename/cli_prefix.rb)
showed a different constructor receiver after extraction with a
prepended prefix check. The parsed type name stayed the same. The
conditional proof remains valid and its stability hypothesis fails
in this run.

**Next action.** Connect the source comparison to the recorded driver
observations. Let a reviewer recheck both from supplied evidence
without executing any supplied files. Report an observed violation
separately from a successful conditional proof.

**Exit test.** Bind both versions to the observations. Reject stale
files, inconsistent observations and swapped directions. Distinguish
a recorded counterexample from a broken proof or missing evidence.

**Then decide.** Identify which claims rely on trusted measurements
and what can be checked solely from the supplied program bytes. Do
not infer all-input safety from passing samples.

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
