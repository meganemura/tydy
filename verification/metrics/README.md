# Daily metrics

Experiment notes for this directory. See [the verification index](../README.md) for the layout and [the plan](../PLAN.md) for the current priority.

Once a day, [the metrics workflow](../../.github/workflows/metrics.yml) measures how far the Lean models reach and which refactorings they back.
It appends one JSON line to `history.jsonl` on the `metrics` branch and publishes a chart and two badges to GitHub Pages.
No number is committed to `main`, so a change to `main` never has to update one.

## What one line holds

| Field | Meaning |
| --- | --- |
| `at`, `tydy` | When the run measured, and the tydy commit it measured |
| `versions` | Ruby and Lean. A number that moves with only these changed comes from a tool, not from tydy |
| `lean.models`, `lean.theorems`, `lean.sorry`, `lean.axioms` | Models in the Lake project (without `Main` and `Audit`), the theorems and lemmas in all its files, and the `sorry` and `axiom` declarations among them |
| `lean.stages` | Each model by the furthest step it reached: `modeled` (only proved) or `certified` (a Ruby replay writes a Lean file from a real tydy run that imports the model, or runs `rename-check`, which checks against what `Main` imports). The step is read from the scripts, not written down |
| `lean.build` | Whether `check.sh` built the models and ran their replays on this run |
| `commands.catalog`, `commands.writes` | The CLI commands in [`commands/`](commands), and those that write |
| `commands.stages` | Each command that writes by the strongest stage of its models: `open` (no Lean model), `modeled`, `certified` |
| `commands.proven` | Commands whose CLI verdict is `proven`. This is the CLI's own check, separate from the Lean models |
| `commands.unlinked` | Models that no command names, such as the CLI parser's |

## Add a model to a command

A command is one file in [`commands/`](commands), so two agents that work on two commands never touch the same file.

```yaml
command: inline-local
lean:
  - InlineLocal
  - PriceTag
```

`lean` names the models in `lean/` that a replay of this command checks. `writes: false` marks a command that only reads, and `proof: proven` a command whose CLI verdict is `proven`.
When a new replay certifies a model for a command, add the model in the same commit.
The first lists come from which replays run which command; correct one where it is wrong.
`measure_test.rb` fails when a command of the CLI has no file, or when a file names a model that is gone.

## Run it by hand

```sh
ruby verification/metrics/measure_test.rb
ruby verification/metrics/measure.rb --detail
ruby verification/metrics/measure.rb > line.json
ruby verification/metrics/site.rb history.jsonl site
```

`--detail` prints the stage of every model and every command.
`backfill.rb` writes a line for each past commit that changed `verification/`. Commits before the command files have `commands: null`.

## First measurement

On 2026-12-13, at tydy `769f555`:

- Lean: 54 models, 195 theorems, 0 `sorry`, 0 `axiom`. 39 models are certified and 15 modeled.
- Commands: 50 in the CLI, 48 of them write. 22 are certified, 0 modeled, and 26 have no Lean model yet. 2 have the CLI verdict `proven`.
