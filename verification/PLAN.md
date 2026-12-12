# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** [The binding proofs](rename/ArgumentOrder.lean)
identify when substituting a local across a block preserves a read or
a write. Four actual expansions would have returned jam instead of tea.
The planner now rejects all four and preserves independent controls.

**Next action.** Test capture in the reverse direction. A method body
uses a bare call to `name`. Its caller has a local with the same name.
After inlining, Ruby can parse that call as a local read. In a checked
edit `name + a` changed the result from jam! to tea!.

**Exit test.** Reparse the actual caller, accounting for the replacement
offset after substitution and other edits. Verify that the bare send
survives. Compare the return and the missing call's effects on CRuby,
refusing an unsafe change without writes. Keep `name()`, `self.name`
and a caller without a conflicting binding eligible.

**Then decide.** Look at other call shapes that can hide or introduce a
method send when a binding changes. Separate evidence about syntax from
evidence about dispatch to a particular method.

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
