# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** [The import experiment](rename/import_sites.rb)
compares resolved type names at surviving sites and checks every
explicit import against the remaining declarations. This detects
silent changes to the meaning of an RBS file when deleting a class.

**Next action.** Check the corresponding class rename. Renaming
`Lib::Gone` to `Lib::New` can redirect `Gone?` to `::Gone?`.
Adding `New` to a wildcard can also capture an unrelated use
of `New?` that previously resolved to `::Lib::Other?`.

**Exit test.** Apply the intended rename to the original resolved
targets. Compare the transformed inventory to the actual results,
including unrelated sites. Check both import orders and explicit
aliases. Require a safe edit or a refusal with unchanged files.

**Then decide.** Look for omitted type positions in the scanner,
including bounds in files without imports. Reuse resolved
declaration checks when introducing literal constants.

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
