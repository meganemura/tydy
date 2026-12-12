# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** [The rename experiment](rename/rename_sites.rb)
checks the intended target at each original site against a newly
resolved RBS environment. It caught both a missed update and an
unrelated alias captured by a wildcard.

**Next action.** Follow references through type parameter bounds
in files without imports. Both `delete-class` and `class` allowed
a method to retain a reference to a missing class in the bound of
`[X < Lib::Gone] () -> X?`.

**Exit test.** Check relative and absolute references, including
an unaffected bound and a local class with the same short name.
Test real renames and deletion refusals. Compare the resolved
targets with declaration membership after the change.

**Then decide.** Inspect remaining type positions such as type
parameter defaults and arguments to module self types. Prioritize
a verified failure where the checker accepts a changed binding.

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
