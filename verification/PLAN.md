# Lean adoption plan for tydy

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** [The inline verifier](rename/check_inline.rb) covers
a fresh local assigned a call chain and read once immediately as a
receiver. It checks either a direct inline or a preliminary String
assertion removal and an inline. The real PriceTag transformation
preserved order and exceptional exits in the model and the CRuby probes.

**Next action.** Count the two-statement, immediate-receiver pattern in
the library and shop. Try the real CLI#line_of inline in a temporary
copy. Model evaluation of nested arguments left to right, retaining the
state and first exception. Represent every local read explicitly before
considering a broader extraction policy.

**Exit test.** Check that an exception in a receiver prevents argument
evaluation. An exception in an argument must skip later arguments and
the send itself. The real edit must preserve the order, and moving or
dropping a call must fail. Keep the existing read-only file verifier
restricted while exploring the broader expression model.

**Then decide.** Compare the remaining scope assumptions and coverage
with the existing proof. Keep reflection, blocks and nonlocal exits out
until there is evidence that they can be checked safely.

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
