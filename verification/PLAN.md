# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** [Modifier checks](rename/Modifier.lean) now
distinguish a postfix guard from an ordinary block whose body can
contain its own temporary. This protects the boundary needed for
the resolver receiver.

**Next action.** Verify a real extraction of `cache` at line 33 of
the RBS 4.3.0 type name resolver. Consider a narrow allowance for
the direct receiver of an indexed `||=` that is the entire statement
or the right side of a simple local assignment.

**Exit test.** Check the extracted and restored source and the
order of receiver, key, read and conditional write on a cache hit,
a miss and an exception. Refuse to move the key or short-circuited
value. Retain protection against earlier calls, skipped arguments,
postfix guards and loops.

**Then decide.** Measure where the narrow exception applies in real
sources. Keep any wider allowance contingent on checking evaluation
order for those contexts too.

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
