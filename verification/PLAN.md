# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** The [forwarding certificate](rename/ForwardShop.lean)
now proves the argument and result equal every input integer at a single
direct site. The validator catches a change that returns the right value
on the only sample input. A second CRuby call confirms the difference.
This example still uses pure expressions, so it cannot see effect order.

**Next action.** Extract two labelled argument evaluations in a closed
fixture. Use distinct labels with identical integer values. Model
left-to-right evaluation and its trace separately from the returned value.
Require a trace-preserving rename, with an independent CRuby comparison.

**Exit test.** A real rename must pass. Swapping the argument expressions
must change the trace even when both the argument values and the return
value agree. Dropping or repeating an evaluation must also fail. Refuse
effects whose observations cannot be reconstructed.

**Then decide.** If traces separate these changes, model an exception in
the first argument and the resulting absence of later effects. Keep the
existing literal and forwarding certificates as controls.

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
