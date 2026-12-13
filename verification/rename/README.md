# Method rename verification

This suite covers method selection, call-site coverage, availability and reflection during rename. It includes the protocol and generated dispatch checks for the standalone Lean checker.

Build and audit from the repository root with `sh verification/check.sh build`. Run the rename replays with `sh verification/check.sh rename`.

## What Lean proves

Under the specified method-table edits and a fresh destination on the receiver path, the renamed call resolves to the original declaration. The [rename theorems](../notes/experiments.md#what-lean-proves) describe the premises and the evidence supplied by Ruby and RBS.

See the [verification index](../README.md) for the other suites and shared model.
