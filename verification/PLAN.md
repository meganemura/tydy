# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** [The operand theorem](rename/Receiver.lean)
characterizes the classification and execution of direct local, string
and method operands of `defined?`. The two inline commands now refuse
to replace these observed locals with nonlocal expressions.

**Next action.** Check the reverse transformation. Extracting the call
from `defined?(value)` into a local made the body of `value` run, changing
the result from method to local-variable. Extracting a string literal
changed expression to local-variable. Both writes passed Steep.

**Exit test.** Reuse the operand theorem in the opposite direction.
Check the classification, a counted method and a raising method on
CRuby. Refuse unsafe extractions without writes. Retain controls for
extracting an ordinary expression outside a probe and for moving an
entire probe when it stays a probe.

**Then decide.** Check other extraction commands that can move a
literal or expression out of a syntax-sensitive context.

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
