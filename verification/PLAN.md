# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** [The constant path experiment](rename/ConstantParent.lean)
found real duplication and reordering of computed parents. The local
planners now refuse those edits. A separate counterexample shows that
a prose mention of frozen_string_literal can change a constant planner's
decision even when Ruby still creates mutable strings.

**Next action.** For inline-constant and extract-constant, determine
whether the actual literal at each relevant site is frozen using Prism.
Compare with CRuby. Test late comments, a prose mention, a shebang,
conflicting directives and a reference in another file.

**Exit test.** Reject an edit that would change two calls from sharing
an object to allocating separate objects or vice versa. Leave both
files intact. Accept genuinely frozen controls. Relate identity in both
directions to the allocation model. Rerun static and dynamic checks.

**Then decide.** Examine a move to another file separately. Identify
whether the destination of a string literal has the same freezing and
encoding behavior as the source before assuming it is safe to move.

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
