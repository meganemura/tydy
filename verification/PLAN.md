# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** The [line replay](rename/line_sensitive_local.rb)
checks five changed CRuby line observations against the source
bytes. The [line transport replay](rename/local_line_transport.rb)
checks that each unchanged `__LINE__` token keeps its line. Equal
total newline counts can hide a changed observation between edits.
Explicit project stack or declaration queries still block local edits.

The [assertion replay](rename/extract_type_assertion.rb) now covers
both directions. It compares the array's type and the assertion
target in the original source, the generated assignment, and the
restored source. A comment on a local read and a CRLF attachment
that cannot be verified stop the edit.

**Next action.** Identify which calls or declarations an explicit
location query can observe. Start with `Method#source_location`
and a direct method reference.

**Exit test.** A query for an unchanged declaration should keep its
observed line. A query whose declaration moves should block the
edit. Compare the positions with CRuby and state how the
queried method was identified.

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
