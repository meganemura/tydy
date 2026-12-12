# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** [Inline imports](rename/inline_imports.rb)
now select the alias to expand in leading declarations.
Independent regeneration preserved five edits. A direct
import of a removed alias still requires a separate change.

**Next action.** Check explicit type arguments in Steep's `# $`
comments. With a root alias for Integer and a nested alias for
String, an unchanged `pick() # $ tea` can select the other alias
when `Lib::tea` is expanded. The method returns nil either way.

**Exit test.** Observe the arguments resolved by Steep on both
sides of a real edit. Compare each position, including another
type argument, and check the unchanged root alias. Preserve
literal values and labels. Keep uncertain parses out of writes.

**Then decide.** Revisit handwritten RBS files with `use`
directives. The resolved declarations may contain enough
information to distinguish a safe wildcard from a dangling
direct import.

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
