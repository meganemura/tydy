# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** [The argument-role theorem](rename/ArgumentOrder.lean)
distinguishes passing a value by position, keyword or hash key. Both
inline commands now preserve shorthand keys. All eight tested rewrites
retained the intended role and six positional mutations lost it.

**Next action.** Prioritize an unreported method reference inside
`defined?`. At `fc925c2`, renaming `Ticket#pair` to `title` rewrote the
definition and RBS while leaving `defined?(pair("tea"))` unchanged.
The CLI reported a proven write with no assumptions. The result changed
from method to nil. Delete and inline also removed that definition.

**Exit test.** Distinguish observing method availability from sending
a message. Use independent source evidence when the checker omits a
site. Prevent a stale reference from passing the rename proof and
protect delete and inline. Include an unrelated name and controls
where availability is unchanged. Check both the CRuby result and that
the method body never runs.

**Then decide.** Check substitutions inside `defined?` separately.
Inlining a literal can turn local-variable into expression. Removing
a local assigned a call can also suppress the call's effects entirely.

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
