# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** A concrete [Lean certificate](rename/Shop.lean)
now replays independently for the closed shop. A fresh rename must
reconstruct it, including the same inventory after checking the edited
signatures. This proves equal integer returns on the extracted data.
The extraction is still a trusted step.

**Next action.** Let the called method accept an integer and return its
parameter. Start with a direct forwarding site. Extract both the formal
parameter and the actual argument from Ruby and check arity against RBS.
Prove preservation for arbitrary input values. Keep the zero-argument
case and the previous certificate as controls.

**Exit test.** Replace a forwarded variable by a literal that happens to
match the test input. Even if that CRuby run agrees, the validator must
refuse the edit and a second input must expose the difference. Regenerate
and independently replay a certificate for a correct rename.

**Then decide.** Once argument identity is checked, use two expressions
with equal values and different effects to isolate evaluation order.
If extraction loses a binding, fix that before modelling effects.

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
