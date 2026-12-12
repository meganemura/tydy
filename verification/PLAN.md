# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** [Selector replay](rename/cli_selector.rb) verified
both directions of a real extraction and caught stale evidence. A
normal rename had an explicit dynamic assumption. The separate check
found no candidate for one of the two formats after the write.

**Next action.** Reuse the same source comparison and replay for
`TypeName.parse(type_name).absolute!` at line 50 of the RBS diff
driver. Extract it into a fresh local and inline it again. Account for
the changed order of computing the type name and reading `RBS::Diff`.

**Exit test.** Under a stable, pure constant lookup, show preservation
for all results, exceptions and state transitions of the moved
expression. Exhibit a concrete observation that differs when lookup
can change or have effects. Reject a wrong argument or stale proof.
Require both real writes and an exact round trip.

**Then decide.** Identify which assumptions can be checked from source
and which must remain visible conditions on replay. Track the separate
Steep diagnostic failure in the review log.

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
