# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** [Indexed receiver extraction](rename/IndexReceiver.lean)
now covers the RBS resolver and restores its source exactly. The
allowance excludes blocks. An existing extraction of a symbol inside
a block can change an outer local that no expression in the block
previously mentioned.

**Next action.** Determine where a proposed local assignment in a
block or lambda actually writes. Refuse a capture of an outer local
before writing either file. Keep the indexed receiver restriction
in place while testing this independently.

**Exit test.** Reproduce the outer value change with a nil argument
and a later read. Compare a fresh block binding, an enclosing block
local and a lambda. Account for shadowing and for a declaration that
only appears after the block. Require unchanged files on refusal.

**Then decide.** Revisit a literal symbol argument under safe
navigation in the RBS validation driver. Require a separate reason
to permit early evaluation and fresh binding in the enclosing block.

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
