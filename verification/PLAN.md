# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** The [survey](rename/survey.rb) found repeated
direct assignments in four of 739 library methods. All four still
exceed the expression grammar even if file restrictions are relaxed.
The shop has another supported body, PriceTag#print_label. Its local
is assigned once and used immediately. The real planner can inline
that local once its type assertion is removed.

**Next action.** Validate a real drop-assertion followed by inline-local
on PriceTag. Prove that a chain evaluated into a fresh local and then
immediately consumed has the same outcome as the concatenated chain.
Keep the proof about the runtime program separate from Steep's type
check and ensure the assertion deletion is the only preliminary edit.

**Exit test.** Produce a replayable proof for the two real edits.
Observe order, state and an exceptional call independently in CRuby.
A swapped strip and upcase can return the same string. That edit must
fail even when the strings coincide. Retain all split checks.

**Then decide.** Evaluate how many real methods match the immediate-use
rule. Before broadening to opaque expressions, identify which evidence
could safely establish order, nonlocal exits and scope independence.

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
