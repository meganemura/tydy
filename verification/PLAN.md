# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** [The probe list theorem](rename/Receiver.lean)
covers extraction and encapsulation together. Both create a private
method, but only encapsulation rewrites field probes. The same inventory
caught four changed method checks and one changed field check.

**Next action.** Check literal reflection on private method names.
At `8ba7eb0`, both commands changed `respond_to?(:title, true)` and
`self.class.private_method_defined?(:title)` from false to true.
A one-argument `respond_to?(:title)` stayed false.

**Exit test.** Distinguish checks that include private methods from
those that exclude them. Cover string and symbol names, a different
name and an unknown visibility flag. Verify both commands with real
Ruby and RBS, including a probe outside the edited method.

**Then decide.** Evaluate reflective dispatch and dynamic names using
concrete observations. Record any scope limits of static name matching.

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
