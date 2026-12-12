# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** [The read theorem](rename/ArgumentOrder.lean) shows
why an effect-free read can still change when moved past a call.
Both `reorder` and `move` now check for closure writes to the same
binding. The two unsafe edits of the tea fixture now refuse.

**Next action.** Apply the existing [allocation model](rename/Allocation.lean)
to method inlining. A mutable argument such as `"tea"` is evaluated
once before entry. Replacing both occurrences of `a` in `a.equal?(a)`
by the literal creates distinct objects. A single read in an iterator can
also evaluate more than once.

**Exit test.** Show the equality change, the loss of a mutation in
`(a << "!") + a` and a single read evaluated twice in a block. Compare
the expanded code on CRuby. Require the real command to refuse without
writes and keep a single use and a genuinely frozen argument eligible.
State which assumptions on allocation and repetition justify the rule.

**Then decide.** Check which other substitutions can defer reading a
variable until after another expression changes it. In particular,
method inlining can move a caller's read into a callee's block.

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
