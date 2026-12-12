# Changelog

## [Unreleased]

- `typeshift refs METHOD` lists every place that reaches a method, and every place that might.
- `typeshift rename METHOD NEW` renames a method, its overrides, its calls, and its RBS, or refuses with the reason and a fix. `--write` writes it and checks that every call still reaches what it reached.
- `--checker steep` runs Steep in process, for a project without scarp.
