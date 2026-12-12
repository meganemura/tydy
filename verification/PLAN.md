# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** [The constructor proof](rename/CliConstructor.lean)
identifies the exact stability condition for moving an argument ahead
of a pure receiver lookup. Both directions of the real edit passed.
Source comparison alone cannot discharge the two lookup assumptions.

**Next action.** Establish what can be checked about the initial
`RBS::Diff` binding. Reconstruct the relevant startup events of the
pinned `exe/rbs` and compare them with the two owners of `Diff` in a
fresh CRuby process. Distinguish the payload class from the CLI driver.

**Exit test.** Confirm the eager payload definition and the separate
driver autoload, including their defining files. Detect a missing
load, a wrong owner or an unqualified reference. State exactly when
a loaded slot supplies an effect-free read in the model.

**Then decide.** Assess whether the remaining stability condition can
be checked from the called code. A successful startup observation
cannot establish the absence of later redefinition.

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
