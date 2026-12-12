# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** [Explicit arguments](rename/type_arguments.rb)
revealed two changes hidden by the same nil return. An old
annotation could select a different alias. Parenthesizing an
expanded first argument could hide the second one from Steep.

**Next action.** Apply the same observation to `class` and
`delete-class`. A surviving `pick() # $ Old` may silently
switch to a root class when `Lib::Old` disappears.

**Exit test.** Observe every explicit argument returned by
Steep before and after a rename. Require the intended class at
the same positions and retain the root class where intended.
Refuse deletion if an argument still names the removed class.
Check qualified names, nested types and unparsed input.

**Then decide.** Extend alias expansion to handwritten RBS
with imports. Check a wildcard, overlapping directives and a
direct import whose target would disappear. Keep signatures
owned by generators outside the writable scope.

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
