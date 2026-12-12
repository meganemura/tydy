# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** [The identity theorem](rename/LiteralSharing.lean)
compares sharing a literal argument with expanding it at any number of
dynamic reads. The method inline planner now refuses repeated uses of a
mutable literal, including one use inside a block or loop.

**Next action.** Check the other direction in which `inline` transports
literals. A string written in the definition can be pasted into a caller
with different file directives. A checked edit changed a returned
string's frozen status. Even a single-file substitution of `"Thé"` into
`"紅茶" + a` can raise an encoding error in the planner.

**Exit test.** Use byte offsets and byte strings consistently during
substitution. Run real same-file and cross-file edits. Compare the
descriptor of a literal in the body with that in the planned caller,
including bytes, encoding and freezing. Preserve compatible controls
and reject a change at any caller before writing files. Check both
directions of a change in freezing and a multibyte case on CRuby.

**Then decide.** Ask whether delaying a caller's variable read until a
point inside the method body can change the value. Inspect captured
bindings and repeated block execution separately from allocation.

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
