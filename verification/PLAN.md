# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** The [guarded split](rename/GuardShop.lean) preserves the
predicate's effects, including an exception, and checks the reaching
assignment of every read on both paths. CRuby distinguished a stale read
in the predicate, early return and fall-through. The shop's actual
ProductCode method still needs chained sends and a conditional pop.

**Next action.** Validate a real split of ProductCode#describe in the
shop fixture. Model literal arguments and ordered calls, including the
discarded result of pop. Compare the enclosing file and RBS so an edit
to the unrelated captured method cannot go unnoticed.

**Exit test.** Regenerate the certificate from the fixture. Exercise
the early return, both mutation paths and a throwing call in CRuby.
Reject changed literals, dropped effects and stale receivers. Rerun
all prior certificates with `sh verification/check.sh`.

**Then decide.** If this works, address the gap between experiments
on fixed methods and validating an arbitrary input pair from disk.
If the mutation can be reordered undetected, fix the call model first.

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
