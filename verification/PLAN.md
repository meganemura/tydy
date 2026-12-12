# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** The [same-name replay](rename/same_name_type_arguments.rb)
pairs calls with distinct literal roles and rejects a duplicate
role. A second example checks the bytes and observed arguments of
two identical call spellings by using their places in the Ruby
tree. It exports the two edits and both selector intervals.

**Next action.** Try the corresponding observations for a type
assertion. Measure the value expression, the local read and the
argument seen by the outer call separately.

**Exit test.** Distinguish an edit that leaves an assertion on the
local read from one that carries it with the expression. Check
what Steep infers for each site and compare CRuby effects.

**Then decide.** State which static observations the edit should
preserve. Keep the runtime claim tied to observed execution and
the checked source fragment.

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
