# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** A successful coverage check now implies that every
supplied site and receiver has a validated path with the original
declaration. An omitted path or a duplicate in its place fails validation.
The source and RBS extractors refuse reopenings that could lose entries.
Completeness of the original inventory is still an assumption.

**Next action.** Change a literal return value while preserving the method
tables and every call path. Test whether the coverage check notices. For
the same small shop, extract integer method bodies from the actual before
and after sources. Define what a call returns by looking up the selected
body in each program. Prove that validation preserves that result for
every required path. Keep CRuby executions as an independent comparison.

**Exit test.** The actual rename must pass. A rewrite from 100 to 0 must
fail even with the same selected owner. A missing body, a second statement,
a side effect, a raise or a computed return must prevent a certificate
unless its semantics is checked. Document the remaining source assumptions.

**Then decide.** If extraction loses evidence, close that gap first.
Once pure literal returns work, test argument forwarding and evaluation
order before adding inheritance features or other refactorings.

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
