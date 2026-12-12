# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** [The CLI proof](rename/CliDispatch.lean)
checks both positional arguments for every listed command. The real
RBS 4.3.0 inventory passes. A real helper outside the list takes two
arguments of the wrong types. Adding its command name passed the shape
check but failed the contract.

**Next action.** Follow the `diff` command across the next two calls.
`RBS::CLI#run_diff` takes two positional arguments, then calls
`RBS::CLI::Diff#run` with two keywords. That method dispatches to a
one-argument `run_diff` or `run_markdown` on the nested receiver.
Check the receiver, argument labels and prepared diff object separately.

**Exit test.** Use the real Ruby and RBS from both owners. Keep
`RBS::Diff` distinct from `RBS::CLI::Diff`. Reject an owner swap, a
lost or mistyped keyword and an unsupported format. Preserve the
earlier theorem and controls. State the assumptions linking the calls.

**Then decide.** Measure whether the inferred receiver and input
contracts translate to a reusable check for a proposed refactoring.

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
