# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** [The argument model](rename/ArgumentOrder.lean) shows
when exchanging two arguments preserves the bindings, effects and
exception seen by any continuation. Four checked writes involving
computed constant parents now refuse without editing files.

**Next action.** Test the distinction between a pure read and a stable
value. With `name = "tea"` and `change = -> { name = "jam" }`, reordering
`pair(name, change.call)` can change the first parameter's value. The
callee of `change.call` writes outside the subtree of the call itself.

**Exit test.** Prove when a local read may cross an arbitrary state
transition, including an exception. Reproduce the change on CRuby and
reject the actual unsafe reorder without writes. Keep positive controls
for literals and independent locals. Check whether a call moving past a
local in other planners needs the same restriction.

**Then decide.** An inline can also substitute a mutable string argument
twice in `a.equal?(a)`. Check whether the existing allocation model and
single-use rule for local inlining transfer to method substitution.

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
