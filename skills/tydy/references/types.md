# Improve type information and inspect cases

These operations need Steep's live view of the project. Work from the configured `Steepfile`, omit `--calls` and plan without `--write`. JSON Lines below come from independent fixture copies and include selected edits.

## drop-assertion

Select a single assignment in a method body, such as `text = label.strip #: String`. The line must end with just the assertion. Plan one removal at a time. Steep checks an isolated copy of the source and compares the expression, the new binding, every read, calls and diagnostics. Keep assertions that supply a type to an empty collection or widen a variable for a later assignment.

```sh
tydy drop-assertion lib/price_tag.rb:4 --write
```

```jsonl
{"edit":{"path":"lib/price_tag.rb","line":4,"kind":"assertion","text":""}}
{"result":{"local":"text","at":"lib/price_tag.rb:4","edits":1,"blockers":0,"verdict":"written","proof":"checked","command":"tydy drop-assertion lib/price_tag.rb:4"}}
```

The assignment now reads `text = label.strip`. The public signature stays the same. For files with `# rbs_inline: enabled` or projects with checked signatures in `sig/generated/`, make `rbs-inline` available on `PATH` so tydy can compare the generated output.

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

## unify-overloads

Choose a private instance method in a class without subclasses or overrides. Its two handwritten overloads must occupy adjacent lines, use plain class types and agree on the parameter names and return type. Only one required positional argument may differ. Keep overloads that relate two arguments or determine the result from the input.

```sh
tydy unify-overloads 'ParcelTag#caption' --write
```

```jsonl
{"edit":{"path":"sig/parcel_tag.rbs","line":4,"kind":"signature","text":"((Integer | Symbol) code) -> String"}}
{"result":{"method":"::ParcelTag#caption","edits":1,"blockers":0,"verdict":"written","proof":"checked","command":"tydy unify-overloads ParcelTag#caption"}}
```

Only the RBS changes. A union may admit a call that previously failed overload resolution. If any diagnostic appears or disappears, a call changes or Steep infers different types inside the method, tydy restores the signature. Review the existing calls before retrying.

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

## rename-type-param

Select the first character of a method type parameter declaration inside the brackets, counting lines and columns from 1. For `def wrap: [T] (T item) { (T) -> T } -> T`, select the `T` in `[T]`. Choose an uppercase name distinct from the other method and class parameters.

```sh
tydy rename-type-param sig/parcel_wrap.rbs:2:14 Item --write
```

```jsonl
{"edit":{"path":"sig/parcel_wrap.rbs","line":2,"column":14,"kind":"type parameter","text":"Item"}}
{"edit":{"path":"sig/parcel_wrap.rbs","line":2,"column":18,"kind":"reference","text":"Item"}}
{"edit":{"path":"sig/parcel_wrap.rbs","line":2,"column":29,"kind":"reference","text":"Item"}}
{"edit":{"path":"sig/parcel_wrap.rbs","line":2,"column":35,"kind":"reference","text":"Item"}}
{"edit":{"path":"sig/parcel_wrap.rbs","line":2,"column":42,"kind":"reference","text":"Item"}}
{"result":{"at":"sig/parcel_wrap.rbs:2:14","to":"Item","edits":5,"blockers":0,"verdict":"written","proof":"checked","command":"tydy rename-type-param sig/parcel_wrap.rbs:2:14 Item"}}
```

Only this overload changes. The references include nested type arguments, bounds and the block. A free class name such as `Item` must still resolve to its original declaration. If the new parameter would capture it, choose another name or first qualify the class as `::Item` where appropriate. Keep generated and published gem signatures unchanged.

## rename-type

Use one Steep target. Give the alias its namespace and supply a lowercase new name without a namespace. Keep published, generic and recursive aliases. The plan refuses generated references and type comments that could refer to either name.

```sh
tydy rename-type Status::state phase --write
```

```jsonl
{"edit":{"path":"sig/status.rbs","line":2,"kind":"definition","text":"phase"}}
{"edit":{"path":"sig/status.rbs","line":3,"kind":"signature","text":"phase"}}
{"result":{"type":"Status::state","to":"phase","edits":2,"blockers":0,"verdict":"written","proof":"checked","command":"tydy rename-type Status::state phase"}}
```

The union stays in the declaration. Parameters, record keys and aliases in unrelated scopes keep their spelling. If a nested alias would capture a reference, qualify that reference first or choose another name.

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

## fits

When choosing a value for an existing keyword, select the first character of the call, including its receiver. Use a single typed signature with an explicit keyword and a simple literal or local as its value. This query is for direct calls inside a method, outside blocks.

In the `fits` fixture, `pay(amount: 0)` follows `return 0 unless tax`. The guard narrowed `tax` from `Integer?` to `Integer`.
Adding a method-level `rescue ArgumentError` with a second `pay(amount: 0)` leaves the following result for the first call unchanged. Only the first call can rely on the assignment to `fee`.

```sh
tydy fits lib/invoice.rb:9:5 --keyword amount
```

```jsonl
{"candidate":{"name":"fee","type":"::Integer","line":7}}
{"excluded":{"name":"memo","type":"::String","line":6,"reason":"substitution changes a call or diagnostic"}}
{"excluded":{"name":"other","type":"untyped","line":6,"reason":"no concrete type"}}
{"candidate":{"name":"tax","type":"::Integer","line":6}}
{"candidate":{"name":"total","type":"::Integer","line":6}}
{"result":{"at":"lib/invoice.rb:9:5","keyword":"amount","method":"::Invoice#pay","expected":"::Integer","candidates":3}}
```

Steep checks substitutions in memory. Read the binding line in the selected file. The fee, tax and total all fit, but only the business rule says which to pay. Review the choice even when there is only one candidate. An empty list is a valid result. The command never writes.

## extract-interface

Choose a required positional parameter used only as the receiver of direct calls to public methods in its project class. Supply a fresh top-level interface name. The command only suggests a contract and refuses `--write`.

```sh
tydy extract-interface 'CatalogBoard#heading' book _Title
```

```jsonl
{"candidate":{"from":"::Booklet","to":"::_Title","signature":"(::_Title book) -> ::String","interface":"interface _Title\n  def title: () -> ::String\nend","exact_matches":["::Booklet","::Brochure"]}}
{"mapping":{"path":"lib/catalog_board.rb","line":2,"column":23,"from":"::Booklet#title","to":"::_Title#title","signature":"() -> ::String"}}
{"result":{"method":"::CatalogBoard#heading","parameter":"book","blockers":0,"verdict":"suggested","warning":"This broadens the contract. At the mapped calls refs and rename would follow the interface and lose the concrete implementation."}}
```

Both classes provide the required public `title` signature. `exact_matches` gives sufficient examples of structural compatibility and may omit other valid subtypes. The interface leaves out `prefixed` because the method never calls it. Each `mapping` identifies one affected call, counting lines and columns from 1. Review these sites and the wider contract with API owners before changing signatures. Keep the concrete type when the method stores the object, passes it on, tests its class or needs overloaded operations.

## fill-case

Select the line starting a single `case` with a subject. Steep must be able to narrow the subject to a finite set of symbols, possibly through a type alias or an earlier guard. Each `when` condition must be a symbol literal. A broad `Symbol` or a dynamic test does not establish an exhaustive list.

```sh
tydy fill-case lib/status.rb:4
```

```jsonl
{"result":{"at":"lib/status.rb:4","missing":[":open"],"complete":false}}
```

This is a successful read-only query. `complete: false` means `:open` has no explicit branch. Read the fallback and ask whether it already handles that value correctly. Adding a branch can make an `else` unreachable or change behavior. Keep any new handling and its tests separate from a refactoring.

## merge-when

Select the first of two adjacent `when` lines. You can also select the `case` line if it has only one matching pair. Steep must know a finite set of symbols. Each selected branch must test a single distinct symbol and run the same plain expressions.

For this example, replace `when :paid, :void then 1` in the shop copy's `lib/status.rb` with these two lines.

```ruby
    when :paid then 1.abs
    when :void then 1.abs
```

```sh
tydy merge-when lib/status.rb:5 --write
```

```jsonl
{"edit":{"path":"lib/status.rb","line":5,"kind":"when","text":", :void"}}
{"result":{"at":"lib/status.rb:5","edits":1,"blockers":0,"missing":[":open"],"verdict":"written","proof":"checked","command":"tydy merge-when lib/status.rb:5"}}
```

The result is `when :paid, :void then 1.abs`. The tests stay in order and `:open` still goes to `else`. Keep branches separate if they bind names, contain comments or rely on different narrowed types. After a write, tydy checks the shared calls against both originals and restores the file if a wider argument selects another overload with a different return type.
