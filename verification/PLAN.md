# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** [The metadata proof](rename/ReaderMetadata.lean)
checks which RBS member owns each annotation and comment. After a
fix to `encapsulate`, adding a reader preserves these associations
in the observed files.

**Next action.** Keep a constant's annotations with its declaration
through `inline-constant` and `move-constant`. Use the locations
supplied by the RBS parser and keep the earlier line checks.

**Exit test.** Ensure removal drops the target's metadata and a
move transfers it to the new owner. Check the RBS AST for adjacent
members, a comment with two annotations and multibyte prefixes.
Detect the previously accepted transfer to a following method.

**Then decide.** Look for further position conversions in class
edits and declaration insertion. Keep the language server's UTF-16
contract separate from the editor's UTF-8 byte positions.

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
