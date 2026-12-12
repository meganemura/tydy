# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** The [heredoc replay](rename/type_argument_heredoc.rb)
keeps a `# $` comment that Steep skips and expands the alias in
the equivalent ordinary interpolation. Steep's observed argument
lists and CRuby's return values agree with the expected edits.

**Next action.** Compare the corresponding attachment rule for
multiline factory arguments. Start with `Data.define` and
`::Data.define`, then check a qualified lookalike and block bodies.

**Exit test.** A checked type refactoring should preserve comments on
factory argument lines that Steep skips and expand only actual type
arguments in the controls. Pin the attachment independently of the
editor and compare both programs in Lean.

**Then decide.** See whether one range check covers multiple cases
before extending it to declaration headers. Keep the rule limited to
the source constructs with independent evidence.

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
