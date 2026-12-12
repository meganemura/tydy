# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** [Early symbol preparation](rename/EarlySymbol.lean)
now permits two real extractions in the RBS validator, with checks on
the edited local bindings and on the value passed to the outer call.

**Next action.** Test the same edit at Steep 2.1.0's signature
validator line 674. Use an RBS alias with a missing namespace to
follow the location argument into an actual diagnostic.

**Exit test.** Restore the original bytes after a real round trip.
Require the alias name range as well as the expected error code
and message. Change the symbol to another valid location key and
detect the resulting range mismatch, even when the code is unchanged.
Keep product type checking separate from this runtime observation.

**Then decide.** Determine how much of the diagnostic contract can
be checked independently from the source and whether other changes
can preserve the location while invalidating a different field.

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
