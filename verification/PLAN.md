# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** The [import comparison](rename/inline_imports.rb)
covers handwritten signatures and independently regenerated Ruby
annotations. The [RBS 4.3.0 parser replay](rename/inline_parser.rb)
checks all six uses of a two-member union after `inline-type` removes
the alias, including results inside Array and optional wrappers.

**Next action.** Try expanding `RBS::InlineParser::Diagnostic::t`
in the same private copy. Its declaration spans eight lines.
Identify the entire standalone declaration and preserve comments
and neighboring declarations.

**Exit test.** Compare both Array elements against the same thirteen
branches. Check a lost branch and a changed surrounding declaration.
Distinguish literal hash marks from comments, refuse shared lines
and preserve non-ASCII text and line endings.

**Then decide.** Use the evidence from these two aliases to decide
which remaining obstacles merit broadening the verifier.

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
