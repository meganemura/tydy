---
name: tydy
description: Refactor Ruby with tydy so the RBS types prove each step - rename, extract, inline, or move a method. Use when a Ruby project checked by Steep or scarp needs a method renamed, lines pulled into a method, a thin method inlined, or a method moved to the class whose facts it reads, and when a refactoring should land apart from a behavior change.
---

# tydy

tydy plans a refactoring from the type checker's view of every call, refuses while anything might reach the method that the types do not settle, and after `--write` runs the checker again and puts the files back if a call changed.
Your job is to choose the step, read what blocks it, fix the types, and run it again. Do not do by hand what tydy refuses: the refusal names a place your edit would break.

## Choose the step

| What you see | Step |
| --- | --- |
| A name that says how, not what, or that hides a library method (`open`, `format`) | `tydy rename METHOD NEW` |
| Callers should always specify a keyword with a literal default | `tydy require-keyword METHOD PARAM` |
| Every caller passes the same literal for a required positional parameter | `tydy inline-param METHOD PARAM` |
| A call such as `Size.new(w, h)` whose arguments are easy to mix up | `tydy data-keywords FILE:LINE` |
| A repeated type in a handwritten signature | `tydy extract-type FILE:LINE:COLUMN NAME` |
| A handwritten RBS alias whose definition is clearer at each use | `tydy inline-type TYPE` |
| A `case` on a finite set of symbols | `tydy fill-case FILE:LINE` |
| Lines in a long method that do one thing | `tydy extract FILE:FIRST-LAST NEW` |
| A method that only forwards to one expression | `tydy inline METHOD` |
| An expression that repeats a private helper's body | `tydy use-method METHOD FILE:LINE` |
| A method that reads only the facts of one parameter (`story.round`, `story.estimates`) | `tydy move METHOD PARAM` |
| A method nothing calls | `tydy delete METHOD` |
| A public method only its own object calls | `tydy private METHOD` |
| A parameter the body never reads | `tydy drop METHOD PARAM` |
| A positional argument a reader cannot tell apart (`record!(score, person)`) | `tydy keyword METHOD PARAM` |
| A parameter name that says how, not what (`h`, `opts`) | `tydy param METHOD OLD NEW` |
| Arguments in an order a reader trips on (`weigh("kg", amount)` next to `price(amount, "yen")`) | `tydy reorder METHOD A,B,...` |
| Parameters that always travel together (`weigh(amount, unit)`, `range(from, to)`) | `tydy group METHOD A,B CLASS` |
| A method that must take something new, before any caller passes it | `tydy add METHOD NAME DEFAULT [--type TYPE]` |
| A constant whose name says how, not what | `tydy constant OLD NEW` |
| A class or a module whose name is not the domain's word | `tydy class OLD NEW --move-file` |
| A class or a module nothing names | `tydy delete-class NAME` |
| A constant that names a literal no reader needs a name for | `tydy inline-constant CONSTANT` |
| A number or a string whose meaning a reader has to guess (`weights.sum + 1`) | `tydy extract-constant FILE:LINE TEXT NAME` |
| A constant that belongs to another class | `tydy move-constant CONSTANT CLASS` |
| Methods that belong together in a module | `tydy extract-module CLASS NAME METHODS` |
| A local that only names a value once, read on the next line | `tydy inline-local FILE:LINE` |
| An expression a reader has to work out (`items.sum(&:price) * (100 + tax) / 100`) | `tydy extract-local FILE:LINE TEXT NAME` |
| A method every subclass needs, written in one of them | `tydy pull-up METHOD` |
| A method only one subclass's instances are called with | `tydy push-down METHOD SUBCLASS` |
| A public method that reads nothing of its object | `tydy static METHOD` |
| An instance variable read in many methods, before its value is computed instead | `tydy encapsulate CLASS @NAME` |
| A rename refused at `&:name` | `tydy block FILE:LINE NAME`, then the rename again |
| A signature that returns `untyped` where the code knows the type | `tydy annotate METHOD` |

A method in the wrong class is the common case. When its body reads another object's facts and nothing of its own, move it to that object. When it reads both, extract the part that reads the other object first, then move that.

METHOD is `Owner#name` or `Owner.name`, as RBS names it.

## Run it

1. Plan without `--write`. The exit status is 0 when it can be written and 1 when it is refused.
2. Read every `blocker`. Each has a `reason` and a `fix`.
3. Fix the types, not the code: most blockers are an `untyped` receiver, and the fix says where the type was lost.
4. Run the plan again until it has no blocker, then add `--write`.
5. Exit 3 means the checker saw a different program after the write; tydy put the files back. Read the `difference` lines.

The self_type fixture has a module whose self type requires `count`. Deleting the method leaves the Ruby code typed but breaks the signature. Exit 3 restores both files.

```sh
tydy delete 'Box#count' --write --checker steep
```

```json
{"edit":{"path":"lib/box.rb","line":6,"kind":"def","text":""}}
{"edit":{"path":"sig/box.rbs","line":10,"kind":"signature","text":""}}
{"result":{"method":"::Box#count","edits":2,"blockers":0,"verdict":"not the same, put back","differences":1,"reason":"signature error after the write: sig/box.rbs:9: RBS::ModuleSelfTypeError: Module self type constraint in type `::Box` doesn't satisfy: `::Box <: ::_Counter`\n  ::Box <: ::_Counter\n    Method `count` is missing"}}
```


For the controllers fixture, pulling up a public action would expose it on sibling controllers. Leave the route on its current controller and move only the shared work into a private helper.

```sh
tydy pull-up OrdersController#create --write
```

```json
{"blocker":{"path":"lib/orders.rb","line":8,"reason":"moving create to ::StoreController could expose it as a Rails action on other controllers","fix":"keep the action on ::OrdersController and share its implementation through a private helper"}}
{"result":{"method":"::OrdersController#create","to":"::StoreController#create","blockers":1,"verdict":"refused"}}
```


Extract two guards from a method returning `Integer?`. The flag lets the caller return nil or zero immediately and keep going only when neither guard matched.

```sh
tydy extract lib/pricing.rb:47-48 special_price --write
```

```json
{"edit":{"path":"lib/pricing.rb","line":47,"kind":"call","text":"special_price_value_returned, special_price_value = special_price(amount)\n    return special_price_value if special_price_value_returned"}}
{"edit":{"path":"lib/pricing.rb","line":50,"kind":"def","text":"\n\n  private def special_price(amount)\n    return [true, nil] if amount < 0\n    return [true, 0] if amount == 0\n    [false, nil]\n  end"}}
{"edit":{"path":"sig/pricing.rbs","line":22,"kind":"signature","text":"\n  private def special_price: (::Integer amount) -> [bool, Integer?]"}}
{"result":{"method":"::Discount#special_price","from":"lib/pricing.rb:47-48","signature":"(::Integer amount) -> [bool, Integer?]","parameters":["amount"],"returns":[],"blockers":0,"verdict":"written","proof":"checked","command":"tydy extract lib/pricing.rb:47-48 special_price"}}
```


An included RBS interface can still require a method that has no callers. With the interface fixture and Steep, deleting its implementation restores the file. The independent RBS check also runs when the checker hides missing definitions.

```sh
tydy delete 'Box#count' --write --checker steep
```

```json
{"edit":{"path":"lib/box.rb","line":2,"kind":"def","text":""}}
{"difference":{"key":"[\"lib/box.rb\", \"Ruby::MethodDefinitionMissing\", \"Cannot find implementation of method `::Box#count`\"]","before":0,"after":1}}
{"difference":{"key":"missing implementation of ::Box#count required by RBS","before":0,"after":1}}
{"result":{"method":"::Box#count","edits":1,"blockers":0,"verdict":"not the same, put back","differences":2}}
```


Make a keyword mandatory. Existing arguments keep their order. A required keyword can still accept nil.

```sh
tydy require-keyword Invoice#payable tax --write
```

```json
{"edit":{"path":"lib/pricing.rb","line":26,"kind":"def","text":"tax:"}}
{"edit":{"path":"lib/pricing.rb","line":31,"kind":"call","text":", tax: nil"}}
{"edit":{"path":"lib/pricing.rb","line":25,"kind":"signature","text":"  #: (Integer, tax: Integer?) -> Integer\n"}}
{"edit":{"path":"sig/pricing.rbs","line":12,"kind":"signature","text":"  def payable: (::Integer, tax: ::Integer?) -> ::Integer\n"}}
{"result":{"method":"::Invoice#payable","edits":4,"blockers":0,"verdict":"written","proof":"checked","command":"tydy require-keyword Invoice#payable tax"}}
```

Move a literal passed by every caller into the method as a local variable. A change to a receiver type in the body puts the files back.

```sh
tydy inline-param Pricing#charge currency --write
```

```json
{"edit":{"path":"lib/pricing.rb","line":9,"kind":"call","text":""}}
{"edit":{"path":"lib/pricing.rb","line":9,"kind":"call","text":""}}
{"edit":{"path":"lib/pricing.rb","line":4,"kind":"def","text":"amount"}}
{"edit":{"path":"lib/pricing.rb","line":5,"kind":"local","text":"    currency = :jpy\n"}}
{"edit":{"path":"lib/pricing.rb","line":3,"kind":"signature","text":"  #: (Integer) -> [ Integer, Symbol ]\n"}}
{"edit":{"path":"lib/pricing.rb","line":2,"kind":"signature","text":""}}
{"edit":{"path":"sig/pricing.rbs","line":2,"kind":"signature","text":"  def charge: (::Integer) -> [ ::Integer, ::Symbol ]\n"}}
{"result":{"method":"::Pricing#charge","edits":7,"blockers":0,"verdict":"written","proof":"checked","command":"tydy inline-param Pricing#charge currency"}}
```

Name the arguments of one Data constructor call. The member order in Ruby, the tuple from `.members` and the two `.new` signatures must agree.

```sh
tydy data-keywords lib/quote.rb:28 --write
```

```json
{"edit":{"path":"lib/quote.rb","line":28,"kind":"keyword","text":"width: "}}
{"edit":{"path":"lib/quote.rb","line":28,"kind":"keyword","text":"height: "}}
{"result":{"at":"lib/quote.rb:28","edits":2,"blockers":0,"verdict":"written","proof":"checked","command":"tydy data-keywords lib/quote.rb:28"}}
```

Select the first character of a type in a handwritten RBS method signature. Lines and columns start at 1. Other occurrences in that class or module are suggestions only.

```sh
tydy extract-type sig/shop.rbs:144:15 labels --write
```

```json
{"candidate":{"path":"sig/shop.rbs","line":145,"column":14}}
{"candidate":{"path":"sig/shop.rbs","line":145,"column":38}}
{"candidate":{"path":"sig/shop.rbs","line":146,"column":25}}
{"edit":{"path":"sig/shop.rbs","line":144,"kind":"signature","text":"labels"}}
{"edit":{"path":"sig/shop.rbs","line":144,"kind":"definition","text":"  type labels = ::Array[::String]\n"}}
{"result":{"type":"labels","edits":2,"blockers":0,"verdict":"written","proof":"checked","command":"tydy extract-type sig/shop.rbs:144:15 labels"}}
```

Expand a project-local alias in handwritten signatures and type comments. Keep the alias if another project uses it. The checker runs again after the edit.

```sh
tydy inline-type Status::state --write
```

```json
{"edit":{"path":"sig/status.rbs","line":3,"kind":"signature","text":"(:paid | :void | :open)"}}
{"edit":{"path":"sig/status.rbs","line":2,"kind":"definition","text":""}}
{"result":{"type":"Status::state","edits":2,"blockers":0,"verdict":"written","proof":"checked","command":"tydy inline-type Status::state"}}
```

List the symbols without an explicit branch. Steep accounts for earlier guards and expands type aliases. An `else` may already handle these values. Adding a `when` can make that fallback unreachable, so this command only reports the names.

```sh
tydy fill-case lib/status.rb:4
```

```json
{"result":{"at":"lib/status.rb:4","missing":[":open"],"complete":false}}
```

A refused plan:

```sh
tydy rename 'Line#label' name --members
```

```json
{"blocker":{"path":"lib/shop.rb","line":56,"reason":"the receiver is untyped, so the call may reach ::Line#label","fix":"the parameter thing of ::Report#loose is untyped in its signature: give it a type"}}
{"result":{"method":"::Line#label","to":"name","family":["::Line#label"],"edits":7,"elsewhere":0,"blockers":1,"assumptions":0,"verdict":"refused"}}
```

After `def loose: (Line thing) -> String` in the signature, the same command with `--write`:

```json
{"result":{"method":"::Line#label","to":"name","family":["::Line#label"],"edits":8,"elsewhere":0,"blockers":0,"assumptions":0,"verdict":"written","proof":"checked","input":"959316af1bcd5d2556aa4471b40ff9a79d4fbbe4505a0afb6561c2d5019bc3c6","command":"tydy rename ::Line#label name --members"}}
```

Use a helper when a statement repeats its body. Choose a line in another instance method of the same class and file, outside blocks. Each read of the parameter must match a read of the same local.

```sh
tydy use-method 'Quote#line_total' lib/quote.rb:5 --write
```

```json
{"edit":{"path":"lib/quote.rb","line":5,"kind":"call","text":"line_total(row)"}}
{"result":{"method":"::Quote#line_total","edits":1,"blockers":0,"verdict":"written","proof":"checked","command":"tydy use-method Quote#line_total lib/quote.rb:5"}}
```

A move:

```sh
tydy move 'Shelf#width' cart --write
```

```json
{"result":{"method":"::Shelf#width","to":"::Cart#width","calls":1,"blockers":0,"verdict":"written","proof":"checked","command":"tydy move ::Shelf#width cart"}}
```

A move refused because the body still reads the class it leaves:

```json
{"blocker":{"path":"lib/shop.rb","line":128,"reason":"the body reads the Shelf it leaves (@cart)","fix":"pass what it needs as an argument, or move by hand"}}
```

Two parameters into one object:

```sh
tydy group Tally#weigh amount,unit Weight --write
```

```json
{"result":{"method":"::Tally#weigh","edits":7,"blockers":0,"verdict":"written","proof":"checked","command":"tydy group Tally#weigh amount,unit Weight"}}
```

`def weigh(amount, unit)` becomes `def weigh(weight)` under `Weight = Data.define(:amount, :unit)`, and `weigh(@cart.sum, "kg")` becomes `weigh(Tally::Weight.new(amount: @cart.sum, unit: "kg"))`.

A rename refused at a symbol proc names the next step in its fix:

```json
{"blocker":{"path":"lib/shop.rb","line":295,"reason":"&:size calls the method by name","fix":"run tydy block lib/shop.rb:295 size, which writes the block out so the type checker sees the call"}}
```

```sh
tydy block lib/shop.rb:295 size --write
```

```json
{"edit":{"path":"lib/shop.rb","line":295,"kind":"block","text":" { _1.size }"}}
{"result":{"block":"size","at":"lib/shop.rb:295","edits":1,"blockers":0,"verdict":"written","proof":"checked","command":"tydy block lib/shop.rb:295 size"}}
```

A constant that only names a literal:

```sh
tydy inline-constant Rate::STANDARD --write
```

```json
{"edit":{"path":"lib/shop.rb","line":168,"kind":"def","text":""}}
{"edit":{"path":"lib/shop.rb","line":172,"kind":"reference","text":"10"}}
{"edit":{"path":"lib/shop.rb","line":182,"kind":"reference","text":"10"}}
{"edit":{"path":"sig/shop.rbs","line":82,"kind":"signature","text":""}}
{"result":{"constant":"::Rate::STANDARD","edits":4,"blockers":0,"verdict":"written","proof":"checked","command":"tydy inline-constant Rate::STANDARD"}}
```

A number that a name would explain:

```sh
tydy extract-constant lib/shop.rb:307 1 EXTRA --write
```

```json
{"edit":{"path":"lib/shop.rb","line":306,"kind":"def","text":"  EXTRA = 1\n\n"}}
{"edit":{"path":"sig/shop.rbs","line":150,"kind":"signature","text":"  EXTRA: Integer\n"}}
{"edit":{"path":"lib/shop.rb","line":307,"kind":"reference","text":"EXTRA"}}
{"result":{"constant":"::Scale::EXTRA","at":"lib/shop.rb:307","edits":3,"blockers":0,"verdict":"written","proof":"checked","command":"tydy extract-constant lib/shop.rb:307 1 EXTRA"}}
```

A method that reads nothing of its object:

```sh
tydy static Tally#weigh --write
```

```json
{"edit":{"path":"lib/shop.rb","line":145,"kind":"def","text":"self."}}
{"edit":{"path":"lib/shop.rb","line":138,"kind":"call","text":"Tally."}}
{"edit":{"path":"sig/shop.rbs","line":74,"kind":"signature","text":"self."}}
{"result":{"method":"::Tally#weigh","to":"::Tally.weigh","blockers":0,"verdict":"written","proof":"checked","command":"tydy static Tally#weigh"}}
```

A class that nothing names:

```sh
tydy delete-class Sticker --write
```

```json
{"edit":{"path":"lib/kiosk.rb","line":1,"kind":"require","text":""}}
{"remove":{"path":"lib/sticker.rb"}}
{"remove":{"path":"sig/sticker.rbs"}}
{"result":{"class":"::Sticker","edits":1,"removes":2,"blockers":0,"verdict":"written","proof":"checked","command":"tydy delete-class Sticker"}}
```

A constant that belongs to another class:

```sh
tydy move-constant Envelope::STAMP Parcel --write
```

```json
{"edit":{"path":"lib/shop.rb","line":205,"kind":"def","text":""}}
{"edit":{"path":"lib/shop.rb","line":187,"kind":"def","text":"  STAMP = \"first class\"\n\n"}}
{"edit":{"path":"lib/shop.rb","line":217,"kind":"reference","text":"Parcel::STAMP"}}
{"edit":{"path":"sig/shop.rbs","line":101,"kind":"signature","text":""}}
{"edit":{"path":"sig/shop.rbs","line":93,"kind":"signature","text":"  STAMP: String\n"}}
{"result":{"constant":"::Envelope::STAMP","to":"::Parcel::STAMP","edits":5,"blockers":0,"verdict":"written","proof":"checked","command":"tydy move-constant Envelope::STAMP Parcel"}}
```

An `assumption` names each file that reads the constant from another file now: that file must load the one where the constant is set.

In a project that writes signatures with rbs-inline, run rbs-inline after it.

Methods that belong together in a module:

```sh
tydy extract-module Bazaar::Stall Charges gross,levy --write
```

```json
{"edit":{"path":"lib/stall.rb","line":14,"kind":"def","text":""}}
{"edit":{"path":"lib/stall.rb","line":17,"kind":"def","text":""}}
{"edit":{"path":"lib/stall.rb","line":7,"kind":"include","text":"    include Charges\n\n"}}
{"edit":{"path":"lib/stall.rb","line":3,"kind":"require","text":"require_relative \"charges\"\n\n"}}
{"edit":{"path":"sig/stall.rbs","line":10,"kind":"signature","text":""}}
{"edit":{"path":"sig/stall.rbs","line":13,"kind":"signature","text":""}}
{"edit":{"path":"sig/stall.rbs","line":5,"kind":"include","text":"    include ::Bazaar::Charges\n\n"}}
{"create":{"path":"lib/charges.rb"}}
{"create":{"path":"sig/charges.rbs"}}
{"result":{"module":"Bazaar::Charges","methods":2,"edits":7,"blockers":0,"verdict":"written","proof":"checked","command":"tydy extract-module Bazaar::Stall Charges gross,levy"}}
```

A `create` line names each new file. The module's RBS takes an interface of what the bodies call on self (here `price`) as its self type. A body that reads an instance variable refuses: read it through a method of the class, and run again.

A class in a file of its name:

```sh
tydy class Ledger Journal
```

```json
{"blocker":{"path":"lib/ledger.rb","line":1,"reason":"lib/ledger.rb is named after Ledger, and an autoloader finds the class by it","fix":"pass --move-file to move it"}}
{"result":{"class":"::Ledger","edits":6,"moves":0,"blockers":1,"verdict":"refused"}}
```

With `--move-file --write`, the file, its signature file, the folders beside them that hold the nested classes, and the `require`s that name them move too:

```json
{"move":{"from":"lib/ledger.rb","to":"lib/journal.rb"}}
{"move":{"from":"sig/ledger.rbs","to":"sig/journal.rbs"}}
{"move":{"from":"lib/ledger/entry.rb","to":"lib/journal/entry.rb"}}
{"move":{"from":"sig/ledger/entry.rbs","to":"sig/journal/entry.rbs"}}
{"result":{"class":"::Ledger","edits":8,"moves":4,"blockers":0,"verdict":"written","proof":"proven","command":"tydy class Ledger Journal --move-file"}}
```

In a project that writes signatures with rbs-inline, run rbs-inline after it; the generated files move with their Ruby file.

When a write is put back because the signatures stopped loading, the result says so in one `reason` instead of listing every call.

## Assumptions

An `assumption` is a place tydy cannot see through, such as `send` with a name built at run time, or library code that calls a hidden `Kernel` method on the object.
A symbol in a class-body call, such as `before_action :check`, is renamed with the method and listed as one.
It does not block. Read each one; if it can reach the method, stop and do the step by hand as a behavior change.
`--strict` makes a literal that spells the name block too.

## Commit

- One tydy step per commit. Put the `command` from the result in the commit message, so a reviewer can run it on the parent and get the same diff.
- `proven` (a rename of a method, a class, or a module) needs no reading of the diff. `checked` (every other step, and `--members`) means the checker saw the same program; a person may read it, but it holds no behavior change.
- Keep behavior changes out of these commits. A step you did by hand is not proven: it goes with the behavior change, where a person reads it.
- A move writes resolved RBS (`::Cart`). In a project that writes signatures with rbs-inline, run rbs-inline after the step and commit its output with it.

## What tydy does not do

Moving a method into a `Data.define` or `Struct.new` block is not supported. Extracting lines with a `return` in the middle requires that the surrounding code ignore the value of the lines and that the lines set nothing read later. For nullable results keep the return outside nested blocks and return one expression at a time.
