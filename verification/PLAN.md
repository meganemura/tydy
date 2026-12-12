# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** The [effects certificate](rename/EffectShop.lean)
proves equal argument values, return value and final log for any initial
log in the two-argument fixture. The order and number of appends matter
even if all integer values agree. Both expressions still always finish.

**Next action.** Model a raise after an append. In a left-to-right call
the first exceptional argument terminates the evaluation. Compare the
exception, accumulated trace and whether the callee ran. Use ordinary
arrays and explicit exception classes in a closed fixture.

**Exit test.** A real rename must preserve the exception and earlier
appends. Moving an effect across the raise or changing the exception
class must fail. CRuby should independently confirm that no later
effect or method entry occurs. Keep the successful path as a control.

**Then decide.** Test whether changing a never evaluated expression
should pass under the stated observations. Consider a second kind of
rewrite once the checker can distinguish unreachable effects safely.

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
