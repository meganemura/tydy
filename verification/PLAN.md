# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** [The sharing model](rename/LiteralSharing.lean)
characterizes the two-read difference between a constant and a string
literal. Real extraction and inlining now refuse misleading directives
and incompatible replacement sites. A move still evaluates its value
only once, so requiring a frozen source would be too restrictive.

**Next action.** Check move-constant on a real cross-file edit. Parse
the proposed destination assignment. Compare its frozen status, bytes
and encoding with the original value. Include indentation of multiline
literals as a potential change to the bytes.

**Exit test.** Exercise both directions of a change in mutability and a
different destination encoding. Show a multiline case that changes the
string. Preserve same-descriptor controls including a mutable string.
Compare CRuby observations before and after each proposed change and
ensure refusals preserve all source and signature files.

**Then decide.** Identify which remaining literal forms or file-level
assumptions can invalidate a supposedly stable constant. Separate
load-order assumptions from literal preservation.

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
