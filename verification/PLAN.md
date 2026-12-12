# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** The [line replay](rename/line_sensitive_local.rb)
checks three changed CRuby line observations against the source
bytes. The editor refuses source shifts that could be seen by
a later `__LINE__` or an explicit project stack query.

The [assertion replay](rename/extract_type_assertion.rb) now covers
both directions. It compares the array's type and the assertion
target in the original source, the generated assignment, and the
restored source. A comment on a local read and a CRLF attachment
that cannot be verified stop the edit.

**Next action.** Identify the source line of each moved and
retained observation. Compare project stack queries that actually
reach shifted calls with an unrelated query in an independent
method. Include `Method#source_location`. Extracting the unrelated
`use(1)` moved a later method declaration from line 7 to line 8,
and its reported location changed with no Steep diagnostic.

**Exit test.** Keep the earlier `__LINE__` control and distinguish
direct, cross-file, and externally supplied stack observations.
State the project inventory and call identity assumptions.

**Then decide.** Use the line and attachment observations to
extend the supported syntax without weakening either check.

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
