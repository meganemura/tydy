# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** [The private reader theorem](rename/Receiver.lean)
distinguishes a changed instance variable probe and a newly available
method. The planner checks both, including implicit calls in Ruby
files outside the checker's input.

**Next action.** Apply the availability check to method extraction.
At `b8b220b`, extracting an ordinary read into a private method named
`title` changed an untouched `defined?(title)` from nil to method.
The same edit preserved `defined?(@title)` because it did not rewrite
the probe itself.

**Exit test.** Compare the two rewrites under the same probe inventory.
Refuse a changed method probe and preserve a field probe, an unrelated
method and a same-named local. Verify Ruby and RBS on real extractions.
Include an implicit probe in a second file.

**Then decide.** Test whether other ways to observe method availability
can detect the new private method even when there is no direct probe.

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
