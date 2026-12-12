# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** [The alias experiment](rename/declaration_owner.rb)
distinguishes the namespace where a name is declared from the
type the alias denotes. A rename can affect either side or both.

**Next action.** Check a collision with an existing class alias.
With `class New = Object`, introducing `Lib::New` can change the
meaning of `New?` inside `Lib::Kept` from `::Object?` to
`::Lib::New?`.

**Exit test.** Observe the original alias declaration and its
normalized type separately. Preserve the reference when it would
be captured. Keep the absolute spelling `::New?` and a relative
reference outside `Lib` unchanged. Compare both checkers and
rebuild the resolved environment after each accepted write.

**Then decide.** Check whether alias chains or imports add
further ambiguity, and whether the effective declaration path
can be recovered without relying on checker diagnostics.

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
