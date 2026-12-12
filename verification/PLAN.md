# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** The [parser replay](rename/inline_parser.rb) now
extracts and inlines the union in the second required argument of
`visit_class_or_module_body`. The new alias is under a class that
inherits from `Prism::Visitor`. Preflight checks its exact site
and meaning before the ordinary post-write checks run.

**Next action.** Try selecting a type expression that itself
spans several lines. In RBS 4.3.0,
`sig/ast/ruby/members.rbs:64:121` starts the return tuple of
`MethodTypeAnnotation.build`. Extract and inline that tuple.

**Exit test.** Compare the three tuple positions, including the
nested Array and two unions, before extraction and after both
writes. Check exact bytes outside the selected span and inserted
declaration. Refuse comments inside the selection so a replacement
cannot discard them.

**Then decide.** Check whether multiline selections require new
range assumptions beyond those for extracting a one-line type.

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
