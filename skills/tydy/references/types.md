# Improve type information and inspect cases

These operations need Steep's live view of the project. Work from the configured `Steepfile`, omit `--calls` and plan without `--write`. JSON Lines below come from independent shop copies and include selected edits.

## annotate

Use `annotate` when the return position is `untyped` and the body supplies a concrete result. Here Steep infers `bool` from the comparison in `heavy?`.

```sh
tydy annotate 'Tally#heavy?' --write
```

```jsonl
{"edit":{"path":"sig/shop.rbs","line":77,"kind":"signature","text":"  def heavy?: (::Integer amount) -> bool\n"}}
{"result":{"method":"::Tally#heavy?","edits":1,"blockers":0,"verdict":"written","proof":"checked","command":"tydy annotate Tally#heavy?"}}
```

If inference still contains `untyped`, trace the first missing type in the body. If a blocker names an untyped **parameter**, establish its contract from callers and update the parameter's source annotation. Return inference does not solve that case.

## extract-type

Use a handwritten, checked RBS method signature. Select the first character of a one-line type with no free type variables. Count both line and column from 1. Pick a fresh, unqualified lowercase alias name.

```sh
tydy extract-type sig/shop.rbs:144:15 labels --write
```

```jsonl
{"candidate":{"path":"sig/shop.rbs","line":145,"column":14}}
{"candidate":{"path":"sig/shop.rbs","line":145,"column":38}}
{"candidate":{"path":"sig/shop.rbs","line":146,"column":25}}
{"edit":{"path":"sig/shop.rbs","line":144,"kind":"signature","text":"labels"}}
{"edit":{"path":"sig/shop.rbs","line":144,"kind":"definition","text":"  type labels = ::Array[::String]\n"}}
{"result":{"type":"labels","edits":2,"blockers":0,"verdict":"written","proof":"checked","command":"tydy extract-type sig/shop.rbs:144:15 labels"}}
```

This names `Array[String]` at one position. `candidate` records identify other occurrences in the same class or module. Only the `edit` records are applied. Decide whether each suggestion expresses the same concept, then locate it again in the edited file. Avoid editing generated signatures as a source of truth.

## inline-type

Expand a local, nonrecursive alias without type parameters when the expansion makes each use clearer. Its declaration is removed. Keep published aliases and documented definitions. Account for other RBS files and type comments before removing a name.

```sh
tydy inline-type Status::state --write
```

```jsonl
{"edit":{"path":"sig/status.rbs","line":3,"kind":"signature","text":"(:paid | :void | :open)"}}
{"edit":{"path":"sig/status.rbs","line":2,"kind":"definition","text":""}}
{"result":{"type":"Status::state","edits":2,"blockers":0,"verdict":"written","proof":"checked","command":"tydy inline-type Status::state"}}
```

## fill-case

Select the line starting a single `case` with a subject. Steep must be able to narrow the subject to a finite set of symbols, possibly through a type alias or an earlier guard. Each `when` condition must be a symbol literal. A broad `Symbol` or a dynamic test does not establish an exhaustive list.

```sh
tydy fill-case lib/status.rb:4
```

```jsonl
{"result":{"at":"lib/status.rb:4","missing":[":open"],"complete":false}}
```

This is a successful read-only query. `complete: false` means `:open` has no explicit branch. Read the fallback and ask whether it already handles that value correctly. Adding a branch can make an `else` unreachable or change behavior. Keep any new handling and its tests separate from a refactoring.
