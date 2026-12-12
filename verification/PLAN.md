# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** [The safe navigation check](rename/SafeNavigation.lean)
distinguishes the once-evaluated receiver from a skipped argument.
The next indexed receiver trial exposed a statement-boundary issue.
An extraction inside a modifier can escape the condition entirely.

**Next action.** Keep the bodies of postfix `if`, `unless`, `while` and
`until` under their guards when identifying the containing statement.
Refuse extraction across a skipped or repeated path. Include a
safe-navigation receiver inside the modifier.

**Exit test.** Check zero, one and repeated evaluations against CRuby,
including a raising expression. Require refusals without changes.
Keep safe extractions in an ordinary multiline body and in a
once-evaluated modifier predicate. Exercise the inverse where supported.

**Then decide.** Return to `cache[context] ||= {}` in the RBS resolver.
Require the indexed receiver itself to run first and once before
relaxing the evaluation-order check for that case.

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
