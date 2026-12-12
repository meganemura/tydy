# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** The [line replay](rename/line_sensitive_local.rb)
reproduces three changed source lines in CRuby and checks their
byte positions in Lean. The editor refuses when a later `__LINE__`
or an explicit project stack query could read a shifted line.

**Next action.** Exercise the inverse inline-local edit with a
trailing type assertion. Observe the expression type and where
the assertion attaches independently of the line check.

**Exit test.** Restore the original bytes for an accepted round
trip. Distinguish a stale assertion, an assertion already attached
to the outer call, and a CRLF comment whose attachment is uncertain.

**Then decide.** Use those observations to select the next
supported syntax. Continue tracking external or indirect
stack observations as a runtime assumption.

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
