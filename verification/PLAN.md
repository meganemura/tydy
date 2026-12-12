# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** [The name-use theorem](rename/Receiver.lean)
distinguishes a send to self from a local read even when the returned
values agree. Inlining now checks copied sends in the reparsed caller.
Four changes were refused and four explicit or independent controls
remained eligible.

**Next action.** Check the other interpretation of `show(name:)`.
If `name` is a parameter, the token represents both the keyword and
its value. The current substitution replaces both. A checked rewrite
of `pair(label)` produced `show(label)`, passing a positional argument
and returning the default for the keyword.

**Exit test.** Preserve the original key while substituting the value.
Use a signature accepting both positional and keyword arguments so
type checking alone cannot detect the difference. Compare an explicit
keyword, a shorthand with a variable, a literal and a hash shorthand.
Verify the actual expanded arguments and the observed return on CRuby.

**Then decide.** A bare parameter under `defined?` observes syntax.
Inlining a string literal can turn local-variable into expression.
Check whether the rule should refuse such a substitution or preserve
the observed classification directly.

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
