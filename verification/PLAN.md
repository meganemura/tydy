# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** [The survey](rename/README.md#reflection-in-the-repository-and-installed-gems)
found 58 private lookup candidates. Literal names covered 37.
Tracing local assignments added no resolved sites in the three trees.
RBS has a finite dispatch at `lib/rbs/cli.rb:151` where the command
selects a method whose name starts with `run_`.

**Next action.** Connect all 16 RBS 4.3.0 CLI command names to the
actual Ruby definitions and `sig/cli.rbs` contracts. Compare a fixed
pair of positional arguments with every reachable signature. Check
the argument order and the origin of each value separately from the
name and arity. Keep the gem read-only.

**Exit test.** Replay the evidence in Lean. Adding `:prototype_file`
should pass a name and arity check but fail the signature contract.
Also change argument preparation or order and require a rejection.
State the assumptions about argument parsing, namespace resolution,
runtime dispatch and mutation. Do not execute the commands.

**Then decide.** Check which other finite dispatch sites admit a
similar contract and where receiver information is still missing.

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
