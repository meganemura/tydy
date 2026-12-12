# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** [The parameter experiment](rename/parameter_sites.rb)
checks the resolved names in bounds, defaults and module self
types. Both omitting an edit and changing an unrelated name can
leave a signature that still passes the type checker.

**Next action.** Check the declaration side of a qualified name.
When `Lib::Gone` becomes `Lib::New`, the old path can remain in
`class Lib::Gone::A = Object`, even on a write marked `proven`.

**Exit test.** Compare the actual declaration path and the target
of the alias separately. Test class and module aliases, unrelated
owners, and nested declarations with a similar spelling. Check
for the same mistake in qualified constant, interface and type
alias declarations. Require an unchanged project on refusal.

**Then decide.** Compare effective type lookup through a renamed
alias with the declared spelling, including cyclic or missing
targets if RBS permits them.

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
