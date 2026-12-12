# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** [The startup proof](rename/CliStartup.lean)
matched the two `Diff` constants in a fresh process with the pinned
source. The initial payload was already loaded. Its later identity
still depends on the code run by the type name computation.

**Next action.** Compare the original and the real extracted driver
in isolated processes up to constructor entry. Track the actual
input to `TypeName.parse`, the owner of `start_with?` and the class
receiving `new`. Test whether a call can return the same parsed
type name and still violate the constructor proof's stability condition.

**Exit test.** Contrast ordinary input, a singleton method on the
argument and a prepended method. Check the effect of option parsing
on the input. Relate the observed class identity to the Lean criterion
and reject a stale or contradictory observation. Execute only trusted
fixtures generated inside the experiment.

**Then decide.** Determine which facts a type signature or a startup
snapshot cannot supply. Keep single-run observations separate from
changes certified for all inputs.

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
