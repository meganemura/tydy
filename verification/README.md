# Refactoring verification

This development suite checks specific properties of Ruby and RBS edits. It combines real tydy runs, independent observations in CRuby, and Lean models and proofs. The CLI's own verdicts are described in the [project README](../README.md#proven-and-checked).

## Where to work

| Area | Ruby replays | Representative Lean model |
| --- | --- | --- |
| Method rename and dispatch | [rename/](rename/) | [Rename](lean/Rename.lean), [Coverage](lean/Coverage.lean) |
| Local extraction, inlining and splitting | [locals/](locals/) | [InlineLocal](lean/InlineLocal.lean), [SplitLocal](lean/SplitLocal.lean) |
| Calls, forwarding, arguments and effects | [calls/](calls/) | [Forward](lean/Forward.lean), [ArgumentOrder](lean/ArgumentOrder.lean), [Effects](lean/Effects.lean) |
| Constants and class edits | [constants/](constants/) | [ConstantMove](lean/ConstantMove.lean), [DeleteClass](lean/DeleteClass.lean) |
| RBS names, signatures and type arguments | [signatures/](signatures/) | [ImportSites](lean/ImportSites.lean), [TypeArguments](lean/TypeArguments.lean) |
| Source syntax, ranges and shared editor behavior | [source/](source/) | [CliSelector](lean/CliSelector.lean), [DiagnosticRange](lean/DiagnosticRange.lean) |

The Ruby replay belongs to the property or transformation it exercises. For example, the [constant location replay](locals/constant_location_transport.rb) lives with local edits because it checks whether a local edit changes the observed location. Cross-cutting checks can import helpers from other areas. General fixture and replay helpers live in [support/](support/).

All areas use one [Lake project](lean/lakefile.toml). The forwarding proof builds on rename coverage. The argument-order and local-allocation models share the [receiver model](lean/Receiver.lean). Ruby scripts generate or replay proof files against those models. The [audit](lean/Audit.lean) checks their proof dependencies. A replay that uses rbs-lean has separate build instructions in the [experiment guide](notes/experiments.md).

## Run a suite

Install the development bundle and the [pinned Lean toolchain](lean/lean-toolchain). Run the complete suite from the repository root with `sh verification/check.sh`. It runs one replay a processor at a time and prints each one's output when it ends. The [CI workflow](../.github/workflows/proofs.yml) uses that same command.

To work in parallel, build and audit once, then give each contributor an area.

```sh
sh verification/check.sh build
sh verification/check.sh rename
sh verification/check.sh locals
```

The named replay suites use the existing build and can be run concurrently. `TYDY_REPLAYS_AT_ONCE` sets how many replays one command runs at a time. Run `build` again after changing a Lean model. Add each recurring Ruby replay to its area's `check.sh`. It runs beside the others, so it writes only to folders of its own. A new Lean module belongs in the shared Lake project. Update the audit when it introduces a new proof entry point.

See the [current plan](PLAN.md), [experiment guide](notes/experiments.md) and [experiment history](notes/history.md) for assumptions, findings and reproduction details.

[metrics/](metrics/) counts the models and the refactorings they back once a day, and keeps the history on the `metrics` branch.
