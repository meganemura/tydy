# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** The new validator rejects the loss of an unrelated method
even when the observed call still reaches its original owner. But a conflicting
definition omitted from both RBS and the checked Ruby files changed a shop bill
from 100 to 0 after a successful rename. Checking the supplied path cannot
guarantee that the inputs include every definition.

**Do next.** Check for literal destination definitions in project Ruby files
outside the type check, including descendants. Keep the unrelated-owner and
opposite-kind cases available. Defer modules and new refactorings.

**Exit test.** Reproduce the change with a reopened class, require a refusal
before writing and byte-identical project files. Recheck the original positive
examples. If this works, prioritize missing receiver paths and the evidence
needed to identify them. If legitimate renames are refused, refine the
receiver test before increasing coverage.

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
