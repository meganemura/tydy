# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** [Eight parameter renames](rename/constructor_bound.rb)
kept the declared method's binding. Five proposals changed the
bound exposed through a generated constructor. The comparison
now checks both stages when a type parameter could collide.

**Next action.** Follow multiline Ruby annotations when inlining
an alias. rbs-inline reads a method bound split across two
comments. Leaving the second line untouched can redirect the
generated bound to another alias after the local one disappears.

**Exit test.** Compare the actual written file to the expected
byte splice, including indentation and non-ASCII text. Regenerate
the signature and verify the selected type. Check the boundary
between continuation lines and ordinary comments. Refuse any
edit that would cut across comment markers.

**Then decide.** Check which other operations need the same
comment grouping. Compare qualified references and imported
ones before and after regeneration.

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
