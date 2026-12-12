# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** [The constant metadata check](rename/ConstantMetadata.lean)
now verifies removal and transfer of ordered comments and annotations
in actual CLI outputs.

**Next action.** Apply the same ownership check to `delete-class` in
a shared signature. Share the conversion of RBS member locations
and contiguous metadata ranges with the constant operations.

**Exit test.** Keep a surviving class free of the deleted class's
documentation and annotations. Test ASCII, Japanese and supplementary
prefixes. Distinguish a class's own declaration from an external
reference and refuse shared code lines. Compare RBS ASTs as well as
bytes. Keep the Ruby and RBS edits separate in the evidence.

**Then decide.** Check other class edits for raw character positions
passed to byte operations and verify the handling of qualified names.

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
