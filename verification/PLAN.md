# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** [Three multiline annotations](rename/continuation.rb)
kept their comment markers, original byte ranges outside the
edit and generated type. Restoring the previous Ruby source
selected a different alias in each regenerated signature.

**Next action.** Check whether `inline-type` can safely expand
an alias imported by `# @rbs use`. The current command asks for
a qualified name even when the actual rbs-inline directives
could resolve the reference unambiguously.

**Exit test.** Compare the type exposed before editing, after
editing and after regeneration. Cover a wildcard, a namespace
alias, reversed directive order, a root alias and an absolute
reference. Leave no direct import of the removed alias behind.
Do not assume that a Steep assertion sees the same imports.

**Then decide.** Measure the remaining refusals for handwritten
RBS files that also contain imports. Distinguish generated
signatures and avoid taking ownership of their source.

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
