# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** [The alias capture experiment](rename/alias_capture.rb)
compares the first matching declaration with the normalized type.
Both can change, or a captured alias can still normalize to the
expected class.

**Next action.** Check capture by a type parameter. Under
`module Lib`, renaming `Lib::Gone` to `Lib::New` can turn the
class in `[New] () -> Gone?` into the type variable `New`.

**Exit test.** Observe the kind of each affected type and its
actual declaration or binder. Test class and method parameters,
an existing absolute path and another overload or singleton method
where the parameter is out of scope. Compare both checkers and
the result from DefinitionBuilder.

**Then decide.** Check nested type positions, including references
under type applications or in the bounds of other parameters.
Retain source positions and type roles when matching repeated
occurrences.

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
