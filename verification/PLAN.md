# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** [The dispatch theorem](rename/Receiver.lean)
compares the result of reflective lookup with a weaker check of the
exception class. Both commands now protect literal names, including
public-only operations whose reason for failure changes.

**Next action.** Recover evidence from local names. At `7654c3c`,
extracting a method changed `name = :title` followed by `send(name)`
from a rescued failure to an actual call. Overwriting the name with
`:label` preserved the behavior. A conditional overwrite left a difference
for one branch.

**Exit test.** Distinguish unconditional and conditional overwrites.
Use symbols, explicit assignment order and a local read at the lookup
site. Verify both commands, including unaffected names, and state which
bindings or control flow the planner cannot establish. Avoid treating
every dynamic name as evidence for a particular target.

**Then decide.** Check whether aliasing or mutation can invalidate
the recovered name, especially for mutable strings.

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
