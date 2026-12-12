# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** The [type assertion replay](rename/extract_type_assertion.rb)
shows that the old extraction changed the array's inferred type and
moved the assertion to a local read. Carrying the comment keeps both
observations. All three Ruby results agree.

**Next action.** Address the line-sensitive runtime cases first.
Extracting the direct argument `__LINE__` changed its CRuby value
from 6 to 5. Extracting a call to a method that reads
`caller_locations(1, 1).first.lineno` did the same. Both edits were
reported as checked with no Steep diagnostics.

**Exit test.** Reproduce both changes and check the source-line
effects of insertion and removal, including an unrelated
`__LINE__` later in the same file. Keep a control whose line
observation is unaffected.

**Then decide.** Resume the inverse inline-local test with
independent observations of the assertion target and inferred type.
When describing an accepted rewrite, state which observations
the checker has evidence for.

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
