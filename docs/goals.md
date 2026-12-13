# Research goals

Make it practical to accept a Ruby refactoring because a machine checked that the specific edit preserves behavior. Develop this as translation validation in Lean 4. The validator receives the actual Ruby and RBS before and after the edit, checks the evidence it needs and establishes a stated preservation property for the supported fragment.

## What success looks like

- **Connect proofs to real edits.** Start with method rename. Link matched call sites and declarations to dispatch, receiver paths and argument binding. Extend to extract, inline, move and parameter changes as their semantic obligations become checkable.
- **Model observable behavior.** Prove preservation of the relevant method selection, values, evaluation order, effects and exceptions. Include source metadata or reflection when a supported program can observe it. Document which language features and observations each proof covers.
- **Validate the preconditions.** Verify coverage, declaration identity and every applicable restriction against the actual edited programs. Give a precise reason when facts are missing or a construct lies outside the supported fragment. A Lean proof file should be independently replayable from a reproducible example.
- **Test claims against Ruby.** Use the real CLI, CRuby, generated cases and representative projects. Preserve a passing control and a minimized change that breaks the property. Use findings to improve the editor, the evidence extractor and the formal model.
- **Reuse type evidence.** Share project fixtures and counterexamples with the RBS semantics work. Use proved properties about types and signatures wherever they justify a step in a refactoring proof. Establish runtime preservation with the observations that the particular edit can change.

Start with one stated property and an independently reproduced edit. Expand the scope when the validator can check new assumptions mechanically. Document which editor verdicts come from the existing type and source checks, which cases replay in Lean, and which proof premises still come from an external extractor.

The [plan](../verification/PLAN.md) holds the current priority and its exit test. The [replay guide](../verification/rename/README.md) describes the supported experiments. The [repository skill](../.agents/skills/tydy-lean-verification/SKILL.md) gives the procedure for reproducing and extending them.
