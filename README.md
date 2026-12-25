# tydy

[![refactorings checked in Lean](https://img.shields.io/endpoint?url=https://meganemura.github.io/tydy/badge-commands.json)](https://meganemura.github.io/tydy/)
[![Lean theorems](https://img.shields.io/endpoint?url=https://meganemura.github.io/tydy/badge-theorems.json)](https://meganemura.github.io/tydy/)

The badges come from [a daily run](https://meganemura.github.io/tydy/). [verification/metrics](verification/metrics/README.md) says what each one counts.

Lean 4 proofs show when a method rename preserves dispatch in a model of Ruby. tydy refactors Ruby code and RBS signatures together.
The name comes from Type + Tidy: tydy tidies Ruby code only where its types prove the change is safe.

In TypeScript, a rename goes through the type checker, which knows what every call reaches.
tydy does that for Ruby with RBS: the type checker (scarp or Steep) says which declaration each call reached, and tydy rewrites the calls that reached the method, its overrides, and its signatures.
Ruby also reaches methods in ways no checker sees: an untyped receiver, `send(:name)`, `&:name`, a template.
tydy finds those by the name, and writes nothing while one is left.
A template's calls are followed too when a caller hands tydy the compiled templates, and a route's calls of an action when it hands the compiled routes ([docs/templates.md](docs/templates.md)).


[Compare refactoring support across languages](docs/refactorings.md).

- [Refactoring commands](docs/commands/README.md)
- [Why a change is blocked](docs/checks/README.md)

## Requirements

Ruby 3.4 or later, and the project's type checker: [scarp](https://github.com/meganemura/scarp) or Steep 2.1.
The calls JSON is described in [docs/calls.md](docs/calls.md).

## Quick start

Add it to the Gemfile of a project that Steep checks:

```ruby
gem "tydy", group: :development
```

```sh
bundle exec tydy rename 'Item#total' price_total
```

```json
{"edit":{"path":"lib/shop.rb","line":8,"kind":"def","text":"price_total"}}
{"edit":{"path":"lib/shop.rb","line":14,"kind":"def","text":"price_total"}}
{"edit":{"path":"lib/shop.rb","line":33,"kind":"call","text":"price_total"}}
{"edit":{"path":"sig/shop.rbs","line":4,"kind":"signature","text":"price_total"}}
{"edit":{"path":"sig/shop.rbs","line":8,"kind":"signature","text":"price_total"}}
{"result":{"method":"::Item#total","to":"price_total","family":["::Item#total","::Gift#total"],"edits":5,"elsewhere":1,"blockers":0,"assumptions":0,"verdict":"renamable"}}
```

`Gift#total` overrides `Item#total`, so it is renamed too. `Box#total` is another method with the same name, so its call stays (`elsewhere`).
Add `--write` to write the rename. tydy then runs the checker again and puts the files back unless every call still reaches what it reached.

When something might reach the method and the types do not say, tydy refuses and says how to fix it:

```json
{"blocker":{"path":"lib/shop.rb","line":56,"reason":"the receiver is untyped, so the call may reach ::Line#label","fix":"the parameter thing of ::Report#loose is untyped in its signature: give it a type"}}
```

## Proven and checked

tydy prints the command and a digest of the files it read.
For a method rename, `proven` means the plan had no blockers and the calls and diagnostics matched after accounting for the new name.
Review the reported assumptions, especially where runtime behavior depends on names or declarations missing from RBS.
The [Lean experiment](verification/README.md) proves a dispatch property under explicit assumptions. The CLI does not run Lean or certify all Ruby behavior.
It means `checked` where a call with no type was taken for the method's because nothing else in the project, its gems, or Ruby has the name; each such call is an assumption, and `--strict` refuses it.
A class rename is `proven` the same way: after the write, each call and each diagnostic is the one before with the old name read as the new one.
This fits a workflow that lands refactorings apart from behavior changes.
Every other step is `checked`: the checker runs after the write, and every call keeps its types and every diagnostic stays (an inline may narrow the types in the body, and a move's calls reach the method in its new class), or the files are put back.
A move writes the signature as resolved RBS (`::Cart`); in a project that writes its signatures with rbs-inline, run rbs-inline after it.
Read-only commands (`refs`, `fits`, and `cop`) report references, interface fit, or type-checked RuboCop rewrite candidates without changing files.
`tydy refs --each FILE` answers every method of FILE, one a line, in one process, and prints one JSON line a method with what `refs METHOD` prints for it.

## Safe commits in CI

`tydy safe BASE HEAD` says which commits of a pull request leave the program as it was, so a person reads only the others.
A commit that names its refactoring in a trailer is run again on the parent and compared:

```text
Say which total it is

Tydy: rename 'Item#total' price_total
```

```sh
tydy safe "origin/$GITHUB_BASE_REF" "$HEAD_SHA"   # github.event.pull_request.head.sha, with fetch-depth: 0
```

Install a fixed version of tydy in that job, not the one the pull request's Gemfile names, and give it `contents: read` and no secret.
Put refactorings before a commit that changes signatures: tydy does not run a step on types that the same pull request wrote.

It prints `safe`, or `read` with each method to read. Passing types alone never make a commit safe. [What it claims](docs/decisions/0006-safe-commits.md).

## For agents

For work on the verifier itself, see the [research goals](docs/goals.md) and the [repository-local Lean verification skill](.agents/skills/tydy-lean-verification/SKILL.md).

[The tydy skill](skills/tydy/SKILL.md) helps a coding agent choose a command by intent, review a plan and respond to a refusal or rollback.
Its six guides include examples with real CLI output, from [checking who calls a method](skills/tydy/references/methods.md) to [changing a signature](skills/tydy/references/parameters.md).
Copy the entire `skills/tydy/` directory, including `references/`, into the project's `.agents/skills/` for Codex or `.claude/skills/` for Claude Code.

---

[Japanese](README.ja.md)
