# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**Why the order changed.** The edit validator caught a changed table that
left an observed call untouched. A real rewrite could still miss an occupied
name in a Ruby file outside the Steepfile. The planner now checks direct
definitions there for known receivers. This leaves a more fundamental
question than adding modules. How does the validator know it has every
receiver path? See the [rename experiments](rename/PLAN.md).

**Next action.** Check coverage for a closed, single-inheritance fixture.
Enumerate possible receivers independently of the submitted paths. Start
with an inventory from the original Ruby classes and literal call sites.
Compare it with RBS and the evidence supplied to the validator. Treat an
unknown subclass as insufficient evidence.

**Exit test.** Introduce a Ruby-only subclass, omit a path, and duplicate a
different path to keep counts equal. Each missing receiver must prevent a
certificate. Prove in Lean that every member of the supplied inventory has
a validated path and inherits the declaration-origin guarantee. State the
remaining assumption that the inventory itself is complete.

**Then decide.** If a path can still be omitted, improve extraction before
adding language features. If coverage holds, test a small return-value
semantics on the same fixtures. Keep mixins and additional refactorings
behind that decision.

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
