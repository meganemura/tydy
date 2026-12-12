# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** The [parser replay](rename/inline_parser.rb) now
checks two unions at eight sites, including an eight-line declaration.
The [byte proof](rename/SignatureBytes.lean) accounts for both entire
files and every intervening span. A lost diagnostic branch makes one
reader inaccurate even when Steep reports the same diagnostics.

**Next action.** Try the inverse change on the same file.
At `sig/inline_parser.rbs:113:56`, extract the union
`Prism::ClassNode | Prism::ModuleNode` as `body_node` inside
`Parser < Prism::Visitor` and inline it again.

**Exit test.** Check the constructor of the enclosing declaration,
the exact position of the selected parameter, both member names and
all untouched bytes at each step. Reject a shared header and a
name collision. Account for qualification and parentheses after the
round trip.

**Then decide.** Compare the evidence available for newly introduced
aliases against the evidence required when removing one.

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
