---
name: tydy-lean-verification
description: Develop or reproduce Lean 4 translation validation in tydy. Use for refactoring semantics, before-and-after evidence, proof replay, conservative refusal, and CRuby counterexamples.
---

# Verify a tydy refactoring with Lean

Work from the tydy root. Read [AGENTS.md](../../../AGENTS.md), [the research goals](../../../docs/goals.md), [the current decision](../../../verification/PLAN.md), and the corresponding [experiment notes](../../../verification/notes/history.md). Use the [tydy command skill](../../../skills/tydy/SKILL.md) when you need to choose or run a product command.

## Reproduce an existing result

Use Ruby 3.3 or later, the development bundle and the Lean version in [lean-toolchain](../../../verification/lean/lean-toolchain). Run the following from the tydy root.

```sh
ruby -S bundle check || ruby -S bundle install
ruby -S bundle exec ruby verification/locals/constant_location_transport.rb
ruby -S bundle exec bin/test test/constant_location_test.rb
```

The replay runs the real CLI against isolated fixtures and independently observes CRuby. For example, `::Parent.const_source_location(:MARKER, false)` reports the same location when the edited declaration belongs to `Tray`. The edit is refused when it would move the observed declaration. The suite also covers lookups that search ancestors.

To replay the example's generated Lean proof, build the shared model in an accessible local rbs-lean checkout. Set `rbs_lean` to its absolute path and use its compatible Lean toolchain.

```sh
rbs_lean=/path/to/rbs-lean
(
  set -eu
  replay=$(mktemp -d)
  trap 'rm -f "$replay/ConstantLocationReplay.lean" && rmdir "$replay"' 0
  ruby -S bundle exec ruby verification/locals/constant_location_transport.rb --emit-lean > "$replay/ConstantLocationReplay.lean"
  cd "$rbs_lean"
  lake build Rbs.ConstantLocation
  lake env lean -DwarningAsError=true "$replay/ConstantLocationReplay.lean"
)
```

The normal proof and replay gate is `sh verification/check.sh`. It uses the local Lean project under `verification/lean/`. The optional proof above can be checked independently when both checkouts are available. Run `sh verification/check.sh build` once before assigning the named replay suites to separate agents. Add each replay to its area's `check.sh`. See the [verification index](../../../verification/README.md).

## Run one iteration

1. Pick one refactoring and one property. Specify the fragment, what a caller can observe and the conditions under which those observations should be preserved. Name a plausible breaking edit and the test that will decide what to do next.
2. Make a small fixture with Ruby and RBS. Plan the edit and run the real CLI with `--write` on a temporary copy. Retain the original and the actual output, including the verdict. Observe both in separate CRuby processes where program state matters. For a refused edit, check that the input bytes stayed unchanged. A manually forced edit can demonstrate why a refusal is needed. Label it separately.
3. Extract evidence independently from both programs. Use Prism or checker results for the facts they expose. Match corresponding sites and declarations using owner, kind and transported byte spans as appropriate. Reject duplicate, stale or incomplete evidence. Check requirements such as complete coverage, freshness, dispatch, visibility and absence of unmodelled behavior only where the claim depends on them.
4. State the behavior in Lean and prove what acceptance of the validator implies. Distinguish a theorem for a fragment from its replay on one fixture. Track the parts of the extractor and runtime that the theorem assumes. Compare observable return values, exceptions, ordered effects, dispatch or metadata as the case requires. Add a deliberate bad edit and a missing-evidence case. Add no `sorry`, `admit` or custom axioms.
5. Connect a product guard only when its assumptions can be checked from the edited programs. Keep refusals actionable. Add the focused check to the relevant existing gate. Run the proof gate and applicable Ruby tests. For changes to `lib/`, regenerate signatures and run the Steep check described in `AGENTS.md`. Record any gate that remains unrun and its reason.
6. Update `verification/PLAN.md` with the result, assumptions, next priority and its exit test. Put detailed measurements in the linked experiment notes. Keep the CLI verdict, the CRuby observation and the Lean guarantee individually identifiable.

## Share evidence about RBS

For a type-dependent property, send the oracle maintainer the commit and replay command, the exact before-and-after Ruby and RBS, stable identities, checker versions and results, and the CRuby observation. Include the missing-evidence or bad-edit example. Reuse the shared model once its premises match facts the tydy extractor can establish.
