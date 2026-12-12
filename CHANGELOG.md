# Changelog

## [Unreleased]

- `typeshift refs METHOD` lists every place that reaches a method, and every place that might.
- `typeshift rename METHOD NEW` renames a method, its overrides, its calls, and its RBS, or refuses with the reason and a fix. `--write` writes it and checks that every call still reaches what it reached.
- `--checker steep` runs Steep in process, for a project without scarp.
- `typeshift extract FILE:FIRST-LAST NEW` moves statements into a new private method, with its RBS from the types Steep knows where the statements start.
- `typeshift inline METHOD` puts a one-expression body in place of every call and removes the method and its RBS.
