---
name: tydy
description: Use tydy for type-aware Ruby refactoring in projects with RBS and Steep or scarp. Find callers, rename or remove methods and classes, extract or inline code, move behavior, change parameters, organize constants and RBS aliases, inspect case coverage, and resolve refused plans or rolled-back writes.
---

# Refactor Ruby with tydy

Choose the smallest step that preserves the requested behavior. Run the plan first. If the user wants an assessment, report the plan and stop before writing.

## Start with one target

Work from the project containing the `Steepfile` or pass `--root DIR` with project-relative paths. Use `bundle exec tydy` when the project bundles tydy. Inspect the working tree and preserve unrelated edits. Establish a baseline with the project's usual type check and focused tests.

For a method, use the RBS owner and quote the name. `'Item#total'` is an instance method, `'Item.find'` a class method. Start with `refs` when callers, overrides or visibility matter. For example, to rename a method in the shop fixture, first run these two read-only commands.

```sh
tydy refs 'Item#total'
tydy rename 'Item#total' price_total
```

The plan ends with this result. The requested method comes first in `family`, followed by the other declarations in owner name order.

```json
{"result":{"method":"::Item#total","to":"price_total","family":["::Item#total","::Gift#total"],"edits":5,"elsewhere":1,"blockers":0,"assumptions":0,"verdict":"renamable"}}
```

`Gift#total` will change too. One same-named call reaches a different declaration. Read the individual edits and confirm that the whole family is in scope.

If signatures rely on assumptions, keep a local JSON Lines report from the same revision. For example, save the output of `sigfactory assumed --json`, `sigfactory assumed --leaks --json` or `sigfactory assumed --roots --json`. You can concatenate the reports from successful runs. Keep them private.

With a one-line report containing the `evidence` object below, `tydy rename 'Item#total' price_total --checker steep --premises review.jsonl` includes these lines.

```json
{"premise":{"row":1,"evidence":{"subject":"the result of ::Gift#total","kind":"unread","what":"unknown call"}}}
{"premises":{"matched":1,"unmatched":0}}
```

Read the original row at the given one-based line number. Links use a method in the family or the path and line of an edit. Review unmatched rows separately for global assumptions and indirect dependencies. The report can be stale. It never supplies a type or changes the rename decision. Only repeat the plan with `--write` after review.

```sh
tydy rename 'Item#total' price_total --write
```

The new name must also be available on subclasses that inherit the method.
For example, add `SaleItem < Item` with its own `price_total` to the shop's Ruby and RBS.
Running `tydy rename 'Item#total' price_total --checker steep` reports this blocker even when the caller only knows about `Item`.

```json
{"blocker":{"path":"","line":0,"reason":"::SaleItem#price_total already exists","fix":"choose another name"}}
```

An anonymous subclass can capture the new name too. On a fresh copy of the shop with `Class.new(Item) { def price_total = 42 }` in `lib/special.rb`, `tydy rename 'Item#total' price_total --checker steep --write` refuses before writing.

```json
{"blocker":{"path":"lib/special.rb","line":1,"reason":"Class.new defines price_total inside its block","fix":"give the class or module a name and declare the method in RBS, or rename it by hand"}}
```

An untyped argument can select the wrong overload even when the next call has a receiver type. In Ruby, assigning the result to a local before calling it gets the same check. With Steep, a keyword splat can be empty even when its hash has a type. An untyped value in `pick({ id: value })` or `pick([value])` can also select another overload. For a nested record or a key missing from the checker output, give the argument a type that selects one overload.
In a shop where `pick(String)` returns a carton and `pick(Integer)` returns a pouch, `pick(flag ? value : 1).parcel_cost` can reach either method.
With `value` untyped, `tydy rename 'Carton#parcel_cost' delivery_price --checker steep` reports this blocker.

```json
{"blocker":{"path":"lib/dispatch.rb","line":12,"reason":"an untyped argument may select another result of ::DispatchDesk#pick before parcel_cost","fix":"give the argument a type that selects one overload"}}
```

The same problem can occur inside a record.
In a shop copy, `Parcel#pick` returns a box for a string ID and a bag for an integer ID.
With `value` untyped in `pick({item: {id: value}}).label`, the checker can supply a record type from the first overload.
Running `tydy rename 'Box#label' title --write --checker scarp` keeps both files unchanged and reports this blocker.

```json
{"blocker":{"path":"lib/parcel.rb","line":12,"reason":"an untyped argument may select another result of ::Parcel#pick before label","fix":"give the argument a type that selects one overload"}}
```

A named keyword rules out a call with no arguments. In a shop copy, `PackingSlip#cap` calls its own `limit`. A separate method saves `Order.where(id: value)` and calls `limit(1)` on that relation. Even when the ID has no type, the relation call is separate. With `Order.where(**options)`, an empty hash could give the zero-argument result instead.

Running `tydy rename 'PackingSlip#limit' capacity --write --checker scarp` changes the packing slip, its caller and its signature. It keeps the relation call.

```json
{"result":{"method":"::PackingSlip#limit","to":"capacity","family":["::PackingSlip#limit"],"edits":3,"elsewhere":1,"blockers":0,"assumptions":0,"verdict":"written","proof":"proven","input":"b5d0888934d9c15a0356fbf04182be1b3b38844702ba71e9fd635b468c007e07","command":"tydy rename ::PackingSlip#limit capacity"}}
```

When a call has a type error, check the diagnostic in the fix before retrying. The line and column in the hint both start at one. For example, in a shop copy, let `Checkout#charge` take an Integer and have `Checkout#run` call `charge("free")`. Running `tydy rename 'Checkout#charge' bill --checker steep` reports this blocker.

```json
{"blocker":{"path":"lib/checkout.rb","line":4,"reason":"the type checker could not resolve the call (error) on self","fix":"check Ruby::ArgumentTypeMismatch at line 4, column 12: Cannot pass a value of type `::String` as an argument of type `::Integer`"}}
```

To ask about many methods, such as every def of an app, give `refs --each` a file with one method a line, or `-` to read stdin. One process reads the calls, the RBS and the sources once and prints one line a method, in the order asked: its exit status and the lines `refs METHOD` prints for it. A name that fails gets `error` and does not stop the others. The command exits 0 only when every method exits 0. In the shop fixture, `printf 'Box#total\ntotal\n' | tydy refs --each - --checker steep` prints this.

```json
{"method":"Box#total","exit":0,"lines":[{"reference":{"path":"lib/shop.rb","line":20,"kind":"def"}},{"reference":{"path":"lib/shop.rb","line":45,"kind":"call"}},{"reference":{"path":"sig/shop.rbs","line":12,"kind":"signature"}},{"result":{"method":"::Box#total","family":["::Box#total"],"references":3,"elsewhere":1,"blockers":0,"assumptions":0,"complete":true}}]}
{"method":"total","exit":2,"error":"a method is Owner#name or Owner.name, not total","lines":[]}
```

If Ruby and RBS both declare an empty `SaleItem < Item` and only `extension.rb` reopens `SaleItem` to define `price_total` on line 2, the same command reports the Ruby definition. Keep the extension in the review even if the Steepfile skips it.

```json
{"blocker":{"path":"extension.rb","line":2,"reason":"::SaleItem#price_total already exists in Ruby","fix":"choose another name"}}
```

If only `extension.rb` declares `class SaleItem < Item` with that method, the same command stops at the missing subclass. Include the file in the Steepfile and describe the inheritance and methods in RBS before retrying. An empty subclass can have descendants that intercept the call too.

```json
{"blocker":{"path":"extension.rb","line":1,"reason":"::SaleItem may inherit from ::Item but is missing from its RBS descendants","fix":"declare the subclass and its superclass in RBS and check the file"}}
```

If `Sticker#text` returns `__method__.to_s`, running `tydy rename 'Sticker#text' caption --checker steep` reports the following.
Check whether callers need the original name before editing by hand. The same applies to `__callee__`.

```json
{"blocker":{"path":"lib/sticker.rb","line":3,"reason":"__method__ observes the method name","fix":"decide which name the method should see and rename it by hand"}}
```

In a shop copy, both `Box` and `Bag` define `label`.
The shop also defines `Box#send(key)` as `Bag.new.public_send(key)`.
Changing `Box.new.send(:label)` to `Box.new.send(:title)` would call the wrong method on the bag.
Running `tydy rename 'Box#label' title --write --checker scarp` leaves both files alone and reports this blocker.

```json
{"blocker":{"path":"lib/parcel.rb","line":9,"reason":"send(:label) names the method by a literal","fix":"rename by hand, or call the method directly"}}
```

The same check applies to `public_send`, `__send__` and `method`.
A method defined in Ruby can replace the dispatcher even if the RBS does not mention it.

In another shop copy, Carton defines `parcel_cost` and replaces `send` with
`__send__(:define_method, [:se, :nd].join) { |key| key }`. The argument to
`Carton.new.send(:parcel_cost)` is data. A literal naming `define_method`,
`define_singleton_method` or `alias_method` anywhere in the Ruby sources
can hide such a replacement, even when the name is computed elsewhere.
Running `tydy rename 'Carton#parcel_cost' delivery_price --write --strict --checker steep`
leaves the files unchanged.

```json
{"blocker":{"path":"lib/parcel.rb","line":6,"reason":"send(:parcel_cost) names the method by a literal","fix":"rename by hand, or call the method directly"}}
```

Mocha returns the names removed by `unstub`. A standalone
`Lamp.any_instance.unstub(:glow)` followed by another statement can be
renamed with `Lamp#glow` when the proxy, subject and cleanup are resolved.
In the doubles fixture, use a method body with
`Lamp.any_instance.stubs(:glow).returns(99)`, `first = Lamp.new.glow` and
`Lamp.any_instance.unstub(:glow)` on lines 22–24, and omit `strays` from Ruby.
The last expression returns the old name, so
`tydy rename Lamp#glow shine --strict --write` exits 1.

```jsonl
{"blocker":{"path":"lib/lamp.rb","line":24,"reason":"unstub(:glow) names the method by a literal","fix":"check the proxy and whether the returned list of names is used before renaming"}}
```

A project method can redirect a Mocha double. In a copy of the doubles fixture with only `Lamp.any_instance.stubs(:glow)` in `doubles`, no `strays` method in Ruby and `def Lamp.any_instance = Torch.any_instance` appended, `tydy rename Lamp#glow shine --strict --write` refuses.

```jsonl
{"blocker":{"path":"lib/lamp.rb","line":22,"reason":"stubs(:glow) names the method by a literal","fix":"rename by hand, or call the method directly"}}
```

A method lookup can lose a method or start finding one. In a small project,
`Shelf#title` returns `"tea"`. A reader calls `Shelf.new.method(key).call`
and rescues `NameError`. Running
`tydy rename 'Shelf#title' heading --strict --write --checker scarp`
leaves the reader and signature unchanged.

```json
{"blocker":{"path":"lib/desk.rb","line":6,"reason":"method looks up a method by a computed name","fix":"use an explicit method name so the lookup can be checked"}}
```

A captured Method can expose its selector. For example,
`Shelf.new.method(:title).name` would change from `:title` to `:heading`.
Keep an immediate invocation such as `Shelf.new.method(:title).call`
when the object is used only to call the method. A stored or returned
Method blocks the rename. A possible replacement of `Method#call`
also blocks the immediate form, including a project definition of `call`.

The same command with `Shelf.new.method(:heading).call` reports this instead.

```json
{"blocker":{"path":"lib/desk.rb","line":6,"reason":"method looks up heading, which the rename can change","fix":"use a direct call to the old method or choose another destination"}}
```

Changing the reader to `Shelf.new.send(:heading)` would turn a rescued
`NoMethodError` into a successful call. The same command refuses it.

```json
{"blocker":{"path":"lib/desk.rb","line":6,"reason":"send can observe the rename through heading","fix":"choose a different destination or call the original method directly"}}
```

Check for predicates such as `respond_to?(:heading)` too. A forwarded
selector such as `__send__(:send, key)` needs an explicit name before
tydy can tell which method the inner send might reach.

With an explicit receiver and a computed name, the predicate can change
for both the old and the new spelling. For `Shelf.new.respond_to?(key)`
the same command reports this blocker.

```json
{"blocker":{"path":"lib/desk.rb","line":6,"reason":"respond_to? checks a computed method name that the rename can change","fix":"use a literal name so the method check can be verified"}}
```

The first argument selects the method. A variable second argument to
`respond_to?(:price, flag)` only controls visibility.

A method on `Shelf` or a superclass can also ask `respond_to?(key)`
without spelling the receiver. When `Shelf#read` does this on line 4,
the command above reports the same risk.

```json
{"blocker":{"path":"lib/desk.rb","line":4,"reason":"respond_to? checks a computed method name that the rename can change","fix":"use a literal name so the method check can be verified"}}
```

A module inclusion or a computed superclass can be missing from RBS.
Even a check in a seemingly unrelated class blocks the rename when the
method name is unknown. A literal for a different name is still allowed.

## Choose by intent

Start with the row that matches the goal. Open just that group's guide for prerequisites, examples and ways past a refusal. The examples use independent fixture copies. Use a name like `_Title` for `_NAME`. Omit `--write` on the first pass in your project.

### [Find callers, rename, restrict access or delete](references/methods.md)

When `--strict` reports a method named at run time, inspect the receiver and the names the call can use. The line and one-based character column point to the message, such as `send` in a chain. Check both the old name and the proposed name.

| When | Plan |
| --- | --- |
| Check who reaches a declaration, including overrides and uncertain sites | `tydy refs METHOD [--strict] [--members]` |
| Check many methods in one process, such as every def of an app | `tydy refs --each FILE` |
| Rename a method family. Use `--members` for a Data member only | `tydy rename METHOD NEW [--strict] [--members]` |
| A symbol proc hides a call needed for a rename | `tydy block FILE:LINE NAME` (use `size` for `&:size`) |
| Calls use only an implicit receiver or `self` and external access can end | `tydy private METHOD` |
| The method has no callers, hooks, routes or external contract | `tydy delete METHOD` |

### [Reshape a method body](references/expressions.md)

| When | Plan |
| --- | --- |
| One expression needs a local name, preserving evaluation order | `tydy extract-local FILE:LINE TEXT NAME` |
| Give one value of a reassigned local its own name | `tydy split-local FILE:LINE NAME` (Steep) |
| An assignment adds no clarity and its value can safely move to its reads | `tydy inline-local FILE:LINE` |
| Whole statements form a new private operation | `tydy extract FILE:FIRST-LAST NEW` |
| A statement matches a private one-argument helper in this class and file | `tydy use-method METHOD FILE:LINE` |
| One caller can bypass a forwarding method that other clients still need | `tydy inline-call METHOD FILE:LINE` |
| One expression can replace every call and the method can disappear | `tydy inline METHOD` |
| Screen or rewrite a RuboCop cop with type checks | `tydy cop COP [FILE:LINE]` |

### [Change arguments and signatures](references/parameters.md)

| When | Plan |
| --- | --- |
| Rename a parameter, including keyword labels at calls | `tydy param METHOD OLD NEW` |
| Make the last required positional parameter a keyword | `tydy keyword METHOD PARAM` |
| Introduce an optional keyword while leaving callers alone | `tydy add METHOD NAME DEFAULT [--type TYPE]` |
| Make an optional keyword mandatory, supplying its literal default where omitted | `tydy require-keyword METHOD PARAM` |
| Omit a keyword where callers repeat its literal default and should follow future changes | `tydy omit-default METHOD PARAM` |
| Remove an unread required positional parameter | `tydy drop METHOD PARAM` |
| Both boolean literals occur and each choice deserves a name | `tydy split-flag METHOD POSITION TRUE_NAME FALSE_NAME` (positions from 1, suggestions only) |
| Keep a used value as a local because all callers pass the same literal | `tydy inline-param METHOD PARAM` |
| Change the order of all required positional parameters | `tydy reorder METHOD A,B,...` |
| Every call of a private helper passes adjacent attributes of an existing object | `tydy preserve-object METHOD` |
| Bundle adjacent required positional parameters into a new Data class | `tydy group METHOD A,B,... CLASS [--as NAME]` |
| Label values at just one existing Data constructor call | `tydy data-keywords FILE:LINE` |

### [Choose where behavior belongs](references/ownership.md)

| When | Plan |
| --- | --- |
| Review a public method for a chain of two calls without arguments | `tydy delegate METHOD SECOND --as NAME` |
| A parameter's class owns the behavior and that parameter can become `self` | `tydy move METHOD PARAM [--as NAME]` |
| All callers of a class method pass a local of that class first | `tydy instance METHOD PARAM` (Steep) |
| A public method needs no instance state or behavior | `tydy static METHOD` |
| The parent can provide the public method to all subclasses outside Rails controller hierarchies | `tydy pull-up METHOD` |
| Every caller uses one direct subclass or its descendants | `tydy push-down METHOD SUBCLASS` |
| Several public methods belong in a new module included by the class | `tydy extract-module CLASS NAME METHODS` |
| A class or module is too long for one file and its members should keep their owner, including plain methods under a bare `module_function` or an adjacent `Data.define` and class reopening | `tydy split CLASS NEW_FILE MEMBERS [--in FILE]` |
| Files belong in another folder of a project that requires them by hand, including paths built with `File.expand_path("..", __dir__.to_s)` | `tydy move-file FILE... FOLDER` |
| Rename internal storage while keeping public method names and a handwritten RBS type | `tydy rename-ivar CLASS @OLD @NEW` |
| Centralize instance variable reads behind a private reader, preserving writes | `tydy encapsulate CLASS @NAME` |

For `move-file`, `File.expand_path("~/prices", __dir__.to_s)` still points into the home directory after a move. A local variable spelled `__dir__` can instead hold any base. With such a local, `tydy move-file lib/tea/pot.rb lib/tea/kitchen --write` reports this blocker.

```json
{"blocker":{"path":"lib/tea/pot.rb","line":6,"reason":"__dir__ is a local variable","fix":"rename the local before moving the file"}}
```

Splitting a constant delays its assignment until the new file loads. If the original body later assigns the same name, keep both writes together. For example, with `Pen, = [String]` after a reopened data class, `tydy split Pens lib/till/receipt_tax.rb Pen --checker steep --write` leaves the files unchanged.

```json
{"blocker":{"path":"lib/pens.rb","line":7,"reason":"code that runs while the class loads assigns Pen","fix":"keep the assignments in their original order"}}
{"result":{"class":"Pens","file":"lib/till/receipt_tax.rb","members":2,"edits":0,"blockers":1,"assumptions":0,"verdict":"refused"}}
```

### [Organize constants and classes](references/names.md)

| When | Plan |
| --- | --- |
| Rename a class or module, optionally moving autoload paths | `tydy class OLD NEW [--move-file]` |
| Put a class or module into a namespace below its own | `tydy class A::B A::C::B` |
| Remove an unused class or module and files left empty | `tydy delete-class NAME` |
| Rename a constant holding a value | `tydy constant OLD NEW` |
| Give a literal a constant name in its class | `tydy extract-constant FILE:LINE TEXT NAME` |
| Replace a constant's references with its literal and remove it | `tydy inline-constant CONSTANT` |
| Relocate a literal constant to another class | `tydy move-constant CONSTANT CLASS` |

### [Improve RBS and inspect branches](references/types.md)

| When | Plan |
| --- | --- |
| Remove a redundant trailing `#: Type` from a local assignment | `tydy drop-assertion FILE:LINE` |
| Steep knows the return type but RBS says `untyped` | `tydy annotate METHOD` |
| Two private RBS overloads differ in one positional argument type | `tydy unify-overloads METHOD` |
| Name one type occurrence in a handwritten RBS method signature | `tydy extract-type FILE:LINE:COLUMN NAME` |
| Rename a method type parameter in one handwritten RBS overload | `tydy rename-type-param FILE:LINE:COLUMN NEW` |
| Rename a project-local alias and its uses in handwritten RBS | `tydy rename-type TYPE NEW` |
| Expand a project-local RBS alias and remove it | `tydy inline-type TYPE` |
| Find local values that type-check in an existing keyword slot | `tydy fits FILE:LINE:COLUMN --keyword NAME` |
| Propose a minimal interface for a class-typed parameter used only as a receiver | `tydy extract-interface METHOD PARAM _NAME` |
| List literal symbols absent from explicit `when` branches | `tydy fill-case FILE:LINE` |
| Join adjacent single-symbol branches with identical bodies and typed calls | `tydy merge-when FILE:LINE` |

### Show that a commit is safe

Land a refactoring in a commit of its own, and name each command in the last paragraph of the message, one `Tydy:` line a step in the order they ran. `tydy safe BASE [HEAD]` runs them again on the parent and compares, so a reviewer reads only the other commits. In a copy of the shop fixture with one such commit and one that changes a number, `tydy safe HEAD~2 --checker steep` prints this and exits 1.

```json
{"step":{"commit":"e642f1c7182d6532b352e17bc4c2dca370e4a8ea","command":"rename 'Item#total' price_total"}}
{"commit":{"sha":"e642f1c7182d6532b352e17bc4c2dca370e4a8ea","subject":"Say which total it is","kinds":["refactoring"],"verdict":"safe"}}
{"read":{"commit":"5108d4c5d7a60439aa825dd074e2a18db109114b","path":"lib/shop.rb","line":20,"name":"Box#total","reason":"changed"}}
{"read":{"commit":"5108d4c5d7a60439aa825dd074e2a18db109114b","path":"lib/shop.rb","line":325,"name":"Bell#chime","reason":"changed"}}
{"commit":{"sha":"5108d4c5d7a60439aa825dd074e2a18db109114b","subject":"Charge more for a box","kinds":[],"verdict":"read"}}
{"result":{"commits":2,"safe":1,"read":1,"verdict":"read"}}
```

Put refactorings before any commit that changes a signature, a type comment, the Steepfile or the Gemfile: after one, a commit with a `Tydy:` line is `read`. Paths in a step stay inside the project. A step may use `--members`, `--strict`, `--as`, `--type`, `--move-file` and `--in`. If a step you ran is not written on the parent, the commit held something the step needs: put that in a commit before it.

When an earlier change to checker inputs prevents replay, `skipped_replays` counts the affected commits under the original commit and path. For example, in a copy of the shop, tag the initial commit `base`, commit one extra newline in `sig/shop.rbs`, then make two empty commits with rename trailers. The last line of `tydy safe base --checker steep` identifies which change to review first.

```json
{"result":{"commits":3,"safe":1,"read":2,"verdict":"read","skipped_replays":{"992ade13b (sig/shop.rbs)":2}}}
```

## Run and read the result

- Replace uppercase placeholders, omit the brackets around optional flags, and pass comma lists as one argument without spaces. Quote exact Ruby text, defaults and RBS types. Lines and the `fits`, `extract-type` and `rename-type-param` columns start at 1. Recheck positions after every edit.
- `safe`, `refs`, `fits`, `delegate`, `split-flag`, `preserve-object`, `extract-interface` and `fill-case` only report findings. For everything else, inspect the plan's JSON Lines, including each `edit`, file operation, `blocker` and `assumption`. An edit line can appear in a refused plan. Read the final `result` and the process exit status.
- By default tydy uses scarp on `PATH`, otherwise Steep. `--checker CMD` selects a checker. If a bundle pins an older scarp, pass an explicit path ending in `/scarp` to run that executable outside the calling bundle. Use `--checker steep` for Steep in process. `extract`, `annotate`, `drop-assertion`, `split-local`, `instance`, `fits`, `delegate`, `split-flag`, `preserve-object`, `extract-interface`, `fill-case`, `merge-when`, `unify-overloads`, `extract-type`, `rename-type-param`, `rename-type` and `inline-type` need Steep even if scarp is installed. For repeated planning on an unchanged snapshot, `--calls FILE` can reuse calls JSON from `scarp check --format=json --calls --exact-joins` (scarp 0.4.0 or later). Omit it for these Steep operations and all writes.
- A template's Ruby blocks a rename unless `--templates DIR` hands tydy the compiled templates and their calls; a write that changes a template also needs `--compile CMD`, which writes DIR again. The same folder can hold noted texts, for calls that only a generator's notes resolve, and what the calls behind one that raises on nil reach (see [references/methods.md](references/methods.md)).
- When the source and compiled template disagree about locals, check every render. A bare name can call a helper when a render omits the local.
- An action that a route reaches without spelling it (`resources :posts` reaches `show`), or whose name picks a template, blocks; the same folder can hold the compiled routes, and then a route that spells the action is renamed with it (see [references/methods.md](references/methods.md)).
- For `fits` in a method with a rescue or ensure clause, check where the call runs. Earlier assignments in the protected body can supply values there. An exception can skip those assignments before a handler runs.
- Treat assumptions as review items. Check framework dispatch, callbacks, serialization and callers outside the project. `--strict` can turn rename assumptions into blockers. If a route or dynamic call depends on the old name, resolve it before proceeding. Never weaken a type to force a plan through.

| Exit | Next action |
| --- | --- |
| 0 | For `refs`, inspect `family`, `complete` and assumptions. For `fits`, review each candidate’s meaning. For `extract-interface`, review the proposed contract and each `mapping`. For `preserve-object`, review the order of the proposed reads and the helper’s new dependency. For `delegate` and `split-flag`, review the new public API before changing any code. For `fill-case`, inspect `missing` even on success. For a feasible plan, rerun with `--write` only after review. A successful write reports `verdict: written`. |
| 1 | Read each blocker's location, `reason` and optional `fix`. Trace `untyped` to its source, narrow a mixed receiver, or select a smaller step. Plan again after a justified change. |
| 2 | Read stderr. Check arguments, quoting, project root, checker availability and flag combinations. If a command is missing, run `tydy` without arguments to see the installed command list. That usage query itself exits 2. |
| 3 | The comparison failed and tydy put the files back. Inspect `difference` records or the final `reason`. Check the working tree. Address the cause before retrying. |

When a declaration forwards to the renamed method, check both the mark and the declaration. On a copy of the forwarding fixture, `tydy rename Order.recent newest --write --checker steep` includes these edits.

```json
{"edit":{"path":"sig/order.rbs","line":9,"kind":"forwarding source","text":"newest"}}
{"edit":{"path":"sig/order.rbs","line":10,"kind":"signature","text":"newest"}}
```

## If the plan stops

A top-level `include` can give `nil` a method through `Object`. Check the indicated module and its signatures before retrying. On a copy of the nil_union fixture with `include Quiet` on the second line of `script/quiet.rb`, `tydy rename 'Owner#label' title --checker steep --write` exits 1 with this blocker.

```json
{"blocker":{"path":"lib/shelf.rb","line":28,"reason":"the type checker could not resolve the call (no_method) on (::Owner | nil)","fix":"check Ruby::NoMethod at line 28, column 17: Type `(::Owner | nil)` does not have method `label`. script/quiet.rb:2 may make nil answer label: check what it defines or mixes in before narrowing the receiver"}}
```

The hint lists up to three more locations and counts any remaining ones. In a fresh copy of the same fixture, put the following in `script/quiet.rb`.

```ruby
include Quiet
include Unseen
class NilClass
  def unrelated = 2
  def label = 3
end
```

Running `tydy rename 'Owner#label' title --checker steep --write` exits 1. The first blocker lists both includes and the relevant definition.

```json
{"blocker":{"path":"lib/shelf.rb","line":28,"reason":"the type checker could not resolve the call (no_method) on (::Owner | nil)","fix":"check Ruby::NoMethod at line 28, column 17: Type `(::Owner | nil)` does not have method `label`. script/quiet.rb:1 may make nil answer label: check what it defines or mixes in before narrowing the receiver. Also check script/quiet.rb:2, script/quiet.rb:5"}}
```

A module can add methods through `included`, `prepended` or `extended`, including hooks inherited from `Module`. Check those methods even when the signature of the module lists no instance methods. The line in the fix is the one that may add a hook: a hook method, a module mixed into that module, or a use that hands the module on. Where only a signature declares the hook, it is the line that mixes the module in.

In a copy of the nil union example, `Shown.included(base)` calls `base.include(Labels)` and `Labels#label` returns a fallback string. With `include Shown` at the top level, `tydy rename 'Owner#label' title --write --checker scarp` keeps the call unchanged and reports this blocker.

```json
{"blocker":{"path":"lib/shelf.rb","line":28,"reason":"the type checker could not resolve the call (no_method) on (::Owner | nil)","fix":"check Ruby::NoMethod at line 28, column 17: Type `(::Owner | nil)` does not have method `label`. lib/shelf.rb:35 may make nil answer label: check what it defines or mixes in before narrowing the receiver"}}
```

For a noted file, changing a signature and checking the plain Ruby file leaves the calls in DIR unchanged. Regenerate DIR before retrying. On the noted fixture with the self note changed to `::String` before generation, `tydy refs 'Host#label' --templates DIR --checker steep` reports this blocker.

```json
{"blocker":{"path":"lib/labelled.rb","line":3,"reason":"the type checker could not resolve the call (no_method) on self","fix":"check Ruby::NoMethod at line 3, column 5: Type `::String` does not have method `label`. This call comes from a noted file: regenerate the --templates folder after changing types or notes"}}
```

If `--compile` fails, fix the command and regenerate the folder from the restored files before retrying. Calls without their notes cannot be compared with the original noted calls. On a copy of the noted fixture with its notes generated in DIR, `tydy rename 'Host#label' title --templates DIR --write --compile false --checker steep` exits 3 with these last two records.

```json
{"difference":{"key":"false failed after the write: ","before":1,"after":0}}
{"result":{"method":"::Host#label","to":"title","family":["::Host#label"],"edits":3,"elsewhere":0,"blockers":0,"assumptions":0,"verdict":"not the same, put back","differences":1}}
```

An empty `refs` result can be valid for an inherited method. A rename needs an editable occurrence, even when the method has no callers. Check the spelling before retrying. In the shop fixture, `tydy rename 'Item#totall' price_total` has an extra `l` and exits with status 1. `tydy refs 'Item#totall'` refuses with the same blocker and `complete: false`.

```json
{"blocker":{"path":"","line":0,"reason":"could not find ::Item#totall in the project","fix":"check the owner, the method name and whether to use # or ."}}
{"result":{"method":"::Item#totall","to":"price_total","family":["::Item#totall"],"edits":0,"elsewhere":0,"blockers":1,"assumptions":0,"verdict":"refused"}}
```

A method can be observed without being called. In a shop copy, `Ticket#run` tests `defined?(pair("tea"))`. Renaming the method alone would change the result from `"method"` to `nil`. Running `tydy rename 'Ticket#pair' title --write --checker steep` reports this blocker and result.

```jsonl
{"blocker":{"path":"lib/ticket.rb","line":6,"reason":"defined? observes whether pair exists","fix":"keep the method name or update the availability check by hand"}}
{"result":{"method":"::Ticket#pair","to":"title","family":["::Ticket#pair"],"edits":2,"elsewhere":0,"blockers":1,"assumptions":0,"verdict":"refused"}}
```

Both planned edits remain unapplied. Check the proposed name too. A probe for a missing method can start succeeding after a rename.

The operand of `defined?` can also be a local. In a shop copy, `Ticket#run` assigns `name = value` and returns `defined?(name)`. Inlining would skip the call to `value` and report `"method"` instead of `"local-variable"`. Running `tydy inline-local lib/ticket.rb:6 --write --checker steep` leaves the assignment intact.

```jsonl
{"blocker":{"path":"lib/ticket.rb","line":6,"reason":"defined? observes name as a local variable and may skip its value","fix":"keep the local assignment before defined?"}}
{"result":{"local":"name","at":"lib/ticket.rb:6","edits":0,"blockers":1,"verdict":"refused"}}
```

A plain local alias can still preserve this classification. A method parameter under `defined?` also needs a local when inlining the method.

Extracting a local has the opposite risk. In a shop copy, `Ticket#run` returns `defined?(value)`. The assignment would run the method even though the original code only checks whether it exists. Running `tydy extract-local lib/ticket.rb:10 value name --write --checker steep` reports the following.

```jsonl
{"blocker":{"path":"lib/ticket.rb","line":10,"reason":"defined? observes the expression and may skip its evaluation","fix":"leave the operand in place or extract the whole defined? expression"}}
{"result":{"local":"name","at":"lib/ticket.rb:10","edits":0,"blockers":1,"verdict":"refused"}}
```

For `return defined?(value)`, selecting `defined?(value)` as a whole keeps the call inside the probe.

A nil receiver skips the arguments to `&.`, including calls nested inside another argument. In a shop copy, line 3 of `lib/tea_label.rb` in `TeaLabel#test` reads `str&.include?(probe)`. Running `tydy extract-local lib/tea_label.rb:3 probe chosen --write --checker steep` leaves the call intact.

```jsonl
{"blocker":{"path":"lib/tea_label.rb","line":3,"reason":"&. may skip the expression when the receiver is nil","fix":"leave the expression inside the call"}}
{"result":{"local":"chosen","at":"lib/tea_label.rb:3","edits":0,"blockers":1,"verdict":"refused"}}
```

With `chosen = probe` on line 3 and `str&.include?(chosen)` on the next line, inlining could suppress an exception from `probe`. Running `tydy inline-local lib/tea_label.rb:3 --write --checker steep` reports the following.

```jsonl
{"blocker":{"path":"lib/tea_label.rb","line":3,"reason":"&. may skip the value of chosen when the receiver is nil","fix":"keep the assignment before the call"}}
{"result":{"local":"chosen","at":"lib/tea_label.rb:3","edits":0,"blockers":1,"verdict":"refused"}}
```

A plain symbol such as `:sale` can also be named before the call. In a shop copy, `PriceBook#price` contains `offer(key, value: rate&.fetch(:sale))`. Running `tydy extract-local lib/price_book.rb:3 :sale component --write --checker steep` leaves `key` and `rate` in their original order.

```jsonl
{"edit":{"path":"lib/price_book.rb","line":3,"kind":"assignment","text":"    component = :sale\n"}}
{"edit":{"path":"lib/price_book.rb","line":3,"kind":"read","text":"component"}}
{"result":{"local":"component","at":"lib/price_book.rb:3","edits":2,"blockers":0,"verdict":"written","proof":"checked","command":"tydy extract-local lib/price_book.rb:3 :sale component"}}
```

This allowance covers a single direct argument written as a plain symbol. Interpolation and method calls can have effects when a nil receiver would have skipped them.

The receiver runs before the nil test. In `lookup(str)&.include?("Tea")`, extracting `lookup(str)` can still be safe.

Check any modifier on the same line. In another shop copy, `lib/tea_label.rb` line 3 reads `probe&.upcase if allowed`. The receiver runs only when `allowed` succeeds. Running `tydy extract-local lib/tea_label.rb:3 probe chosen --write --checker steep` leaves it under that condition.

```jsonl
{"blocker":{"path":"lib/tea_label.rb","line":3,"reason":"other code runs before the expression in its statement, or may skip or repeat it","fix":"extract the code that runs first, or extract by hand"}}
{"result":{"local":"chosen","at":"lib/tea_label.rb:3","edits":0,"blockers":1,"verdict":"refused"}}
```

Put the body on its own line inside a multiline `if`, `unless`, `while` or `until` to give the assignment a place inside the guard. A loop can also repeat its predicate.

In `price = cache[key] ||= amount`, `cache` runs once before the index and before the optional call to `amount`. The expression may stand alone or be assigned to a local directly in a method body. In a shop copy with that assignment on line 3 of `PriceBook#price`, run `tydy extract-local lib/price_book.rb:3 cache saved --write --checker steep`.

```jsonl
{"edit":{"path":"lib/price_book.rb","line":3,"kind":"assignment","text":"    saved = cache\n"}}
{"edit":{"path":"lib/price_book.rb","line":3,"kind":"read","text":"saved"}}
{"result":{"local":"saved","at":"lib/price_book.rb:3","edits":2,"blockers":0,"verdict":"written","proof":"checked","command":"tydy extract-local lib/price_book.rb:3 cache saved"}}
```

To restore the original expression, run `tydy inline-local lib/price_book.rb:3 --write --checker steep`.

```jsonl
{"edit":{"path":"lib/price_book.rb","line":4,"kind":"read","text":"cache"}}
{"edit":{"path":"lib/price_book.rb","line":3,"kind":"assignment","text":""}}
{"result":{"local":"saved","at":"lib/price_book.rb:3","edits":2,"blockers":0,"verdict":"written","proof":"checked","command":"tydy inline-local lib/price_book.rb:3"}}
```

This allowance applies only to the receiver itself. The key follows it and a cache hit skips the right hand side.

When a direct positional argument has the sole selector on its line,
`extract-local` can keep a trailing Steep `# $ String` on the new
assignment. An argument inside `Data.define` may be checked differently
by Steep. In a copy with `pick() # $ String` inside that factory call,
running `tydy extract-local lib/tray.rb:6 'pick()' saved --write --checker steep`
leaves the original argument in place.

```jsonl
{"blocker":{"path":"lib/tray.rb","line":6,"reason":"cannot preserve the explicit type arguments during extraction","fix":"keep the call and its type annotation together"}}
{"result":{"local":"saved","at":"lib/tray.rb:6","edits":0,"blockers":1,"verdict":"refused"}}
```


A trailing assertion on an array or call can also travel with a
direct positional argument on its own line. In a copy with
`[1] #: Array[String | Integer]` on line 5, running
`tydy extract-local lib/tray.rb:5 '[1]' saved --write --checker steep`
keeps the assertion on the array.

```jsonl
{"edit":{"path":"lib/tray.rb","line":4,"kind":"assignment","text":"    saved = [1] #: Array[String | Integer]\n"}}
{"edit":{"path":"lib/tray.rb","line":5,"kind":"read","text":"saved"}}
{"result":{"local":"saved","at":"lib/tray.rb:5","edits":2,"blockers":0,"verdict":"written","proof":"checked","command":"tydy extract-local lib/tray.rb:5 [1] saved"}}
```

Moving a local can shift the line seen by `__LINE__` or a stack
query. In a copy with `__LINE__` on a separate argument line, run
`tydy extract-local lib/tray.rb:6 __LINE__ saved --write --checker steep`.
The command refuses before writing the shifted lines.

```jsonl
{"blocker":{"path":"lib/tray.rb","line":6,"reason":"__LINE__ could change when source lines move","fix":"keep the source line positions unchanged"}}
{"result":{"local":"saved","at":"lib/tray.rb:6","edits":0,"blockers":1,"verdict":"refused"}}
```

A line break added at one edit can cancel a line break removed at
another. Before writing, tydy follows each unchanged `__LINE__`
into the proposed file and checks its line there. An observation
between the edits can still move even when the total line count
stays the same.

A direct `method(:marker).source_location` can stay valid through
an edit if every possible visible `def marker` stays on its
original line. Tydy refuses if an override moves or if it sees
an alias or other unsupported method binding.

In a copy where `Tray` inherits `marker` on line 2, run
`tydy extract-local lib/items.rb:7 1 saved --write --checker steep`.
The inherited declaration stays on line 2.

```jsonl
{"edit":{"path":"lib/items.rb","line":7,"kind":"assignment","text":"    saved = 1\n"}}
{"edit":{"path":"lib/items.rb","line":7,"kind":"read","text":"saved"}}
{"result":{"local":"saved","at":"lib/items.rb:7","edits":2,"blockers":0,"verdict":"written","proof":"checked","command":"tydy extract-local lib/items.rb:7 1 saved"}}
```

An unrelated later declaration can also move. In a copy where
`method(:marker).source_location` reads its definition line, running
`tydy extract-local lib/tray.rb:4 1 saved --write --checker steep`
refuses the line shift.

```jsonl
{"blocker":{"path":"lib/tray.rb","line":4,"reason":"source_location in lib/tray.rb can observe a moved source line","fix":"keep the source line positions unchanged"}}
{"result":{"local":"saved","at":"lib/tray.rb:4","edits":0,"blockers":1,"verdict":"refused"}}
```

For `::Parent.const_source_location(:MARKER, false)`, local extraction
and inlining can preserve the single direct assignment inside `Parent`.
Tydy checks its file and line. A later `Tray::MARKER` does not participate
in this lookup. In a fixture where `Parent::MARKER` stays on line 2 and
`Tray::MARKER` follows `Tray#value`, run
`tydy extract-local lib/tray.rb:7 1 saved --write --checker steep`.

```jsonl
{"edit":{"path":"lib/tray.rb","line":7,"kind":"assignment","text":"    saved = 1\n"}}
{"edit":{"path":"lib/tray.rb","line":7,"kind":"read","text":"saved"}}
{"result":{"local":"saved","at":"lib/tray.rb:7","edits":2,"blockers":0,"verdict":"written","proof":"checked","command":"tydy extract-local lib/tray.rb:7 1 saved"}}
```

Changing the query in that fixture to `::Tray.const_source_location(:MARKER, false)`
makes the same command refuse the moved definition. Missing definitions
and competing or dynamic assignments stay guarded.

```jsonl
{"blocker":{"path":"lib/tray.rb","line":7,"reason":"const_source_location in lib/tray.rb can observe a moved source line","fix":"keep the source line positions unchanged"}}
{"result":{"local":"saved","at":"lib/tray.rb:7","edits":0,"blockers":1,"verdict":"refused"}}
```

Inherited lookup, `::Tray.const_source_location(:MARKER)` or with `true`,
follows any finite single-opening superclass chain starting at `Tray` until
the first class with the only direct `MARKER`. Each superclass step must be
established earlier in the same file or in another project file loaded
earlier by a top-level `require_relative` (with no `require` or
`require_relative` in that superclass file), and no module may be included
into or prepended to any class in that chain. In a fixture where
`Parent::MARKER` is on line 2 and `Tray < Parent` has only `use`, `value`
and `position`, the same command writes.

```jsonl
{"edit":{"path":"lib/tray.rb","line":7,"kind":"assignment","text":"    saved = 1\n"}}
{"edit":{"path":"lib/tray.rb","line":7,"kind":"read","text":"saved"}}
{"result":{"local":"saved","at":"lib/tray.rb:7","edits":2,"blockers":0,"verdict":"written","proof":"checked","command":"tydy extract-local lib/tray.rb:7 1 saved"}}
```

Adding `class Tray; include Comparable; end` to the end of that file
makes it refuse, because a module between `Tray` and `Parent` can supply
the location. An autoload or a `const_set` refuses in the same way.
`include Mixin` inside `Tray`, when `Mixin` defines `MARKER`, also
stays refused: both lookups select `Mixin`, and the fragment does not
check that declaration's line. A module prepended to `Parent` that
also defines `MARKER` refuses and names the two different owners.
The file is left unchanged.

```jsonl
{"blocker":{"path":"lib/tray.rb","line":12,"reason":"cannot identify the declaration for const_source_location in lib/tray.rb (const_get selects Mixin, const_source_location selects Mixin)","fix":"keep the source line positions unchanged"}}
{"result":{"local":"saved","at":"lib/tray.rb:12","edits":0,"blockers":1,"verdict":"refused"}}
```

The plain refusal, for an include that is not that direct layout, stays:

```jsonl
{"blocker":{"path":"lib/tray.rb","line":7,"reason":"cannot identify the declaration for const_source_location in lib/tray.rb","fix":"keep the source line positions unchanged"}}
{"result":{"local":"saved","at":"lib/tray.rb:7","edits":0,"blockers":1,"verdict":"refused"}}
```

Check the enclosing method before choosing a name in a block. In a shop copy, `PriceBook#price` sets `chosen = :before`, iterates over `rows` and returns `chosen`. Line 5 contains `entry&.fetch(:after)`. The assignment `chosen = :after` would overwrite the method's local even when `entry` is nil. Running `tydy extract-local lib/price_book.rb:5 :after chosen --write --checker steep` reports the following.

```jsonl
{"blocker":{"path":"lib/price_book.rb","line":5,"reason":"chosen may capture a local from an enclosing scope","fix":"choose a fresh name unused outside the block or lambda"}}
{"result":{"local":"chosen","at":"lib/price_book.rb:5","edits":0,"blockers":1,"verdict":"refused"}}
```

Choose a fresh name and check the reads after the block. Ruby can bind an assignment to an outer variable even when the original block never mentioned it.

Constants have a separate classification. In a shop copy, `Ticket#run` returns `defined?("tea")` in a file with frozen string literals. Running `tydy extract-constant lib/ticket.rb:10 '"tea"' LABEL --write --checker steep` keeps the result `"expression"`.

```jsonl
{"blocker":{"path":"lib/ticket.rb","line":10,"reason":"defined? observes the literal before it becomes a constant","fix":"leave the literal inside defined?"}}
{"result":{"constant":"::Ticket::LABEL","at":"lib/ticket.rb:10","edits":0,"blockers":1,"verdict":"refused"}}
```

In another copy, `LABEL = "tea"` is already defined and the probe is `defined?(Ticket::LABEL)`. Running `tydy inline-constant Ticket::LABEL --write --checker steep` keeps the result `"constant"`.

```jsonl
{"blocker":{"path":"lib/ticket.rb","line":10,"reason":"defined? observes LABEL before it becomes a literal","fix":"keep the constant and its defined? check"}}
{"result":{"constant":"::Ticket::LABEL","edits":0,"blockers":1,"verdict":"refused"}}
```

For a private reader, check both the instance variable and the method name. In a shop copy, `Ticket#label` reads `@title` and `Ticket#run` returns `defined?(@title)`. Running `tydy encapsulate Ticket @title --write --checker steep` lists a proposed edit to the ordinary read but leaves both files untouched.

```jsonl
{"edit":{"path":"lib/ticket.rb","line":4,"kind":"read","text":"title"}}
{"blocker":{"path":"lib/ticket.rb","line":7,"reason":"defined? observes @title as an instance variable","fix":"keep the instance variable or write the reader by hand"}}
{"result":{"reader":"title","edits":1,"blockers":1,"verdict":"refused"}}
```

When `Ticket#run` instead returns `defined?(title)`, adding a reader could turn nil into `"method"` without touching that line. The same command reports this blocker.

```jsonl
{"blocker":{"path":"lib/ticket.rb","line":7,"reason":"defined? observes whether title exists","fix":"keep the instance variable or update the availability check by hand"}}
{"result":{"reader":"title","edits":0,"blockers":1,"verdict":"refused"}}
```

Method extraction can also introduce `title`. In the same shop copy with `defined?(title)`, running `tydy extract lib/ticket.rb:4 title --write --checker steep` reports the probe on line 7. Choose a different name for the helper. A check of `@title` on line 7 can stay in place because the extraction changes only the selected read.

```jsonl
{"blocker":{"path":"lib/ticket.rb","line":7,"reason":"defined? observes whether title exists","fix":"choose another method name"}}
{"result":{"method":"::Ticket#title","from":"lib/ticket.rb:4-4","signature":"() -> void","parameters":[],"returns":[],"blockers":1,"verdict":"refused"}}
```

Check the RBS insertion point too. In a fresh shop copy, `Tea#value` reads `@title`. In `sig/tea.rbs`, put `class Tea`, `@title: String?`, `%a{ticket}` and `def value: () -> String? end` on four lines. Running `tydy encapsulate Tea @title --write --checker steep` leaves the annotation on `value`.

```jsonl
{"blocker":{"path":"sig/tea.rbs","line":4,"reason":"the RBS end for ::Tea shares a line with another declaration","fix":"put end on a line of its own"}}
{"result":{"reader":"title","edits":0,"blockers":1,"verdict":"refused"}}
```

The second argument to `respond_to?` can include private methods. In a shop copy with `Ticket#label` reading `@title` and `Ticket#run` returning `respond_to?(:title, true)`, running `tydy encapsulate Ticket @title --write --checker steep` keeps the answer false.

```jsonl
{"blocker":{"path":"lib/ticket.rb","line":7,"reason":"respond_to? may observe the new private method title","fix":"keep the instance variable or update the availability check by hand"}}
{"result":{"reader":"title","edits":0,"blockers":1,"verdict":"refused"}}
```

The one-argument form of `respond_to?` ignores private methods. In `self.class.private_method_defined?(:title, false)`, false instead excludes ancestors. The class itself still gains the private helper. Running `tydy extract lib/ticket.rb:4 title --write --checker steep` in this version reports the following.

```jsonl
{"blocker":{"path":"lib/ticket.rb","line":7,"reason":"private_method_defined? may observe the new private method title","fix":"choose another method name"}}
{"result":{"method":"::Ticket#title","from":"lib/ticket.rb:4-4","signature":"() -> void","parameters":[],"returns":[],"blockers":1,"verdict":"refused"}}
```

With `send(:title) rescue nil` in `Ticket#run`, the new private reader could start running and return a value. Running `tydy encapsulate Ticket @title --write --checker steep` in this shop copy flags the send.

```jsonl
{"blocker":{"path":"lib/ticket.rb","line":7,"reason":"send may observe the new private method title","fix":"keep the instance variable or update the availability check by hand"}}
{"result":{"reader":"title","edits":0,"blockers":1,"verdict":"refused"}}
```

A public-only lookup can also change. With `public_method(:title).call rescue nil`, both versions return nil, but Ruby gives a different reason for the lookup failure. Running `tydy extract lib/ticket.rb:4 title --write --checker steep` reports that difference.

```jsonl
{"blocker":{"path":"lib/ticket.rb","line":7,"reason":"public_method may report title as private instead of missing","fix":"choose another method name"}}
{"result":{"method":"::Ticket#title","from":"lib/ticket.rb:4-4","signature":"() -> void","parameters":[],"returns":[],"blockers":1,"verdict":"refused"}}
```

The name in `send(name)` can come from an assignment. In a shop copy, `Ticket#run` assigns `name = :title` before `send(name) rescue "missing"`. Running `tydy extract lib/ticket.rb:4 title --write --checker steep` reports the same risk as a literal send.

```jsonl
{"blocker":{"path":"lib/ticket.rb","line":8,"reason":"send may observe the new private method title","fix":"choose another method name"}}
{"result":{"method":"::Ticket#title","from":"lib/ticket.rb:4-4","signature":"() -> void","parameters":[],"returns":[],"blockers":1,"verdict":"refused"}}
```

An unconditional `name = :label` before the send can clear the blocker. A conditional assignment can leave `:title` in place. When the assignment is `name = [:title].first`, tydy cannot establish the name from the assignments it supports. The same command reports this separately.

```jsonl
{"blocker":{"path":"lib/ticket.rb","line":8,"reason":"send reads name, whose method name is unknown","fix":"use an explicit method name or keep the existing code"}}
{"result":{"method":"::Ticket#title","from":"lib/ticket.rb:4-4","signature":"() -> void","parameters":[],"returns":[],"blockers":1,"verdict":"refused"}}
```

When a name is copied, check the value at the copy. In a shop copy, `Ticket#run` assigns `key = :title`, `saved = key`, then `key = :label` before `send(saved) rescue nil`. Running `tydy extract lib/ticket.rb:4 title --write --checker steep` still finds a send of `title`.

```jsonl
{"blocker":{"path":"lib/ticket.rb","line":10,"reason":"send may observe the new private method title","fix":"choose another method name"}}
{"result":{"method":"::Ticket#title","from":"lib/ticket.rb:4-4","signature":"() -> void","parameters":[],"returns":[],"blockers":1,"verdict":"refused"}}
```

With `:label` saved first, the same extraction can proceed even if `key` later holds `:title`. A conditional copy or a mutable string still needs a manual check.

| Signal | What to try |
| --- | --- |
| Untyped receiver | Follow the first untyped link. Correct the parameter or instance variable contract, or try `annotate` on a producer returning `untyped`. |
| Same name reaches several owners | Inspect the RBS family. Check the actual object types before narrowing. An interface call may need a coordinated API change. |
| A call goes through an interface | An interface is structural, so any object may stand behind it. When a generator knows every class behind it, `%a{implemented_by: ::A, ::B}` on the interface lists them. tydy then reads the call as a call on those classes and the classes below them, and renames the interface member with them. tydy trusts the list as it trusts any other RBS. It refuses a list that names something other than a class, a class that no RBS declares or that lacks a method of the interface, or that leaves out a class that includes a module whose self type is the interface. A generator writes `%a{implemented_by_includers}` in place of the list where the classes are the ones that include such a module. With no list, a rename of a class's method goes on where the RBS gives all the interface's methods to no class outside the method's family, and no other class of the project has the name or a `method_missing`. Where it does, name the interface's method: `tydy rename '_Paper#total' amount` renames it in every class that fits. Read the assumption, which names those classes ([methods](references/methods.md#when-a-value-is-typed-only-by-an-interface)). |
| A call reaches a method and a forwarder of it | A relation answers a model's class method by calling it, so a call on a relation, or on a union of both, reaches two declarations. When a generator proved the forwarding, `%a{forwards_to: ::Order.recent}` on the forwarder's member says so. tydy then renames the forwarder's declaration and its calls with the source. Rename the source, not the forwarder. tydy refuses a mark with another name, a source no RBS declares, a chain of marks, an override of the forwarder, and a Ruby definition of either name on the forwarding class or a known subclass. A subclass missing from RBS can also block the rename. If a Ruby assignment could give a class or namespace a second spelling, check definitions under that spelling and subclasses that use it. This includes `const_set`. A computed constant name or a saved `method(:const_set)` makes any matching Ruby definition suspect. Only a known spelling can be traced through a superclass reference. The check compares constant names across namespaces and can refuse an unrelated assignment. |
| A mailer action is called on the class | Action Mailer answers `Notifier.welcome` through `method_missing` with the instance action `Notifier#welcome`. When a generator writes `%a{mailer_action: notifier application_mailer}` on `def self.welcome`, listing the mailer's view prefixes with its own first, tydy renames the class method with the action as one family and moves the action's views under the first prefix (`move` lines). It refuses a view of the action under a parent's prefix, a view that already has the new name, a locale file that holds the action's key under the mailer's scope, a file that names the template path or chooses templates or view paths, a `def self.welcome` in the project, a rename that starts at the class method, and an annotation that is in a library's signature, names no prefix, or has no instance action beside it. |
| A call on a receiver that may be nil | The checker refuses `x.name` on `(::A | nil)` when nil has no such method. tydy reads it as a call on `::A` and the classes below it, since nil would raise, and renames or leaves it as for a typed call. An alternative may be a class with interfaces, `(::A & ::A::_Unsaved)`: the class answers, as long as no interface of it declares the name. It refuses when an alternative is not a class or does not answer the name, when nil answers the name or declares its own `method_missing`, and when the new name is one nil answers. A text of the project that may give nil the name, such as `NilClass.include(Quiet)` or a `def` on Object, counts as well. An exception handler can also observe the method name on nil. |
| Calls with the same name start together | Regenerate calls JSON with end positions or rerun with the checker. In `line.line`, both calls start at the same column. The first may reach `Cart#line` and the second `Line#line`. |
| An unchecked file, template, callback or route names the target | Find the runtime entry point. Extend check coverage where appropriate. Preserve public names that the framework still uses. |
| A block hides a send or a splat hides an argument | Try `block` for a single yielded value. Trace the actual keys or positions before expanding forwarded arguments. |
| Calls change after extraction | Keep type guards, assignments used later and side effects in the caller. Try a smaller range. |
| A new RBS diagnostic appears | Follow the signature path and line in `reason`. Check interface requirements, module self types and generated declarations. |
| Steep reports `Ruby::RBSError` in a Ruby file | Check the type assertion or annotation at the reported line and column. |

When a call on a nullable receiver raises, `NoMethodError#name` contains the
selector. For example, in a project with `items: Shelf?`, a call to
`items.title` on line 6 followed by `rescue NoMethodError => error` and
`error.name.to_s` would change its result on nil. Running
`tydy rename Shelf#title heading --strict --write --checker scarp` exits 1.

```json
{"blocker":{"path":"lib/desk.rb","line":6,"reason":"lib/desk.rb:7 may observe the name of title in the exception raised on nil","fix":"check whether items can be nil before calling title (receiver type (::Shelf | nil))"}}
```

The check for implicitly nullable lookups follows values returned by `case`, `begin` and `rescue` expressions.

For a receiver returned by an RBS interface method, tydy reads the overloads
and their annotations from the interface declaration.

RBS also marks lookups such as `Array#first` with
`implicitly-returns-nil`. With an empty array, `items.first.title`
can raise even when the checker reports a non-null receiver. In the same
example with `items` typed as `Array[Shelf]` and `items.first.title` on
line 6, the same command exits 1 with this blocker.

```json
{"blocker":{"path":"lib/desk.rb","line":6,"reason":"::Array#first can return nil before title despite its return type","fix":"check the implicitly-returns-nil annotation and rule out nil at this call"}}
```

The check follows recorded receiver chains and simple local assignments.
A literal selector such as `items.first.send(:title)` also blocks a rename.
On an empty array, replacing `:title` with `:to_i` would return zero instead
of raising. With `items.first&.send(:title)`, Ruby skips the send on nil.

For a call such as `pick(items).title`, it also checks the final expression
and explicit returns of matching Ruby definitions, including direct delegation.
For leading required parameters and explicit keywords, the check follows the
corresponding argument at each Ruby call site. With `def pick(item) = item`
and `pick(items.first).title` on line 7, renaming `Shelf#title` to `to_i`
with `--strict --write` exits 1 and leaves both files untouched.

```json
{"blocker":{"path":"lib/desk.rb","line":7,"reason":"::Array#first can return nil before title despite its return type","fix":"check the implicitly-returns-nil annotation and rule out nil at this call"}}
```

With `def pick(items, item = items.first) = item` and `pick(items).title`
on line 7, the same command prints the same blocker. Passing `Shelf.new` as
the second argument skips that default. The check also follows an omitted
keyword whose default reads a missing element.

With `def pick(item, chosen = item) = chosen`, the check follows the earlier
argument in `pick(items.first).title`. Supplying `chosen` skips that default.
For `def pick(item) = item`, both `pick(*[items.first]).title` and
`pick(*[*[items.first]]).title` on line 7 give the same blocker.
When a type error hides the selected method, any expanded element can
supply the result.

A local array can change through another reference. With
`args = []; args << items.first; pick(*args).title` on line 7, the same
command refuses because the expanded argument can change the result.

```json
{"blocker":{"path":"lib/desk.rb","line":7,"reason":"an expanded argument can supply nil before title","fix":"pass the arguments explicitly and check for implicitly-returns-nil lookups before renaming"}}
```

For `def pick(item:) = item`, the check also follows the keyword in
`pick(**{item: items.first}).title`. A mutable hash can change before
the call just as an array can.

A method can return an argument through another method. With
`def pass(item) = item`, `def pick(item) = pass(item)` and
`pick(items.first).title` on line 8, the same rename stops here.

```json
{"blocker":{"path":"lib/desk.rb","line":8,"reason":"::Array#first can return nil before title despite its return type","fix":"check the implicitly-returns-nil annotation and rule out nil at this call"}}
```

Check the empty case separately for fields, dynamic definitions and calls
whose implementation the checker cannot identify.

The check covers rescue bindings in project Ruby, reads of the current
exception and possible handlers in template text. A caller can capture the
exception under a class alias and pass it to another method. Even an
unrelated binding can block a rename. Check external error handlers too.

A read that gives the same under both names does not block: `error.class`,
`raise error`, or `error.message.include?("no such shelf")`. A handler that
only reports the exception is an assumption. With
`rescue => error` on line 4 of `app/mend.rb` and nothing but
`Rails.logger.error "Failed: #{error.message}"` in its body,
`tydy rename 'Owner#label' title` prints this line, and `--strict` refuses.

```json
{"assumption":{"path":"app/mend.rb","line":4,"reason":"the code here only reports an exception, in the log, to Sentry, or in the text of a failed test, so where nil did not answer the method, that report will say the new name; no other program is taken to read it there"}}
```

Before you accept it, check whether an alert or a search outside the project
matches the old name in the log.

With `%a{mailer_action: notifier application_mailer}` on `def self.welcome` and `def self.receipt`, and the templates `app/views/notifier/welcome.html.erb` and `welcome.text.erb`, `tydy rename 'Notifier#welcome' greet_guest --write` prints:

```jsonl
{"edit":{"path":"lib/notifier.rb","line":5,"kind":"def","text":"greet_guest"}}
{"edit":{"path":"lib/notifier.rb","line":22,"kind":"call","text":"greet_guest"}}
{"edit":{"path":"sig/notifier.rbs","line":3,"kind":"signature","text":"greet_guest"}}
{"edit":{"path":"sig/notifier.rbs","line":7,"kind":"signature","text":"greet_guest"}}
{"move":{"from":"app/views/notifier/welcome.html.erb","to":"app/views/notifier/greet_guest.html.erb"}}
{"move":{"from":"app/views/notifier/welcome.text.erb","to":"app/views/notifier/greet_guest.text.erb"}}
{"result":{"method":"::Notifier#welcome","to":"greet_guest","family":["::Notifier#welcome","::Notifier.welcome"],"edits":4,"elsewhere":0,"blockers":0,"assumptions":0,"moves":2,"verdict":"written","proof":"proven","input":"3d07496a07bf3e721fde886638e4921c87670e781541b298799ecbaf22bc07d2","command":"tydy rename ::Notifier#welcome greet_guest"}}
```

The call `Notifier.welcome(name)` in `lib/notifier.rb` line 22 is renamed with the action. A rollback moves the views back.

In a small shop where `Cart#line` returns a `Line` and `Line#line` returns a string, `tydy rename 'Cart#line' first_line --write` changes `line.line` to `first_line.line`. Check that the other call stays in place.

```json
{"result":{"method":"::Cart#line","to":"first_line","family":["::Cart#line"],"edits":3,"elsewhere":1,"blockers":0,"assumptions":0,"verdict":"written","proof":"proven","input":"36ddf5946535674463aabac7e7fb57e33d85b839214ef529643f438ba9e0aa9a","command":"tydy rename ::Cart#line first_line"}}
```

A mutable string can be shared by several reads. In a copy of the shop fixture, `TeaLabel#create` assigns `text = "Tea"` on line 3 of `lib/tea_label.rb`, runs `text << "!"`, then returns `text`. Running `tydy inline-local lib/tea_label.rb:3 --write --checker steep` leaves it unchanged.

```jsonl
{"blocker":{"path":"lib/tea_label.rb","line":3,"reason":"inlining text may create a different string at each read","fix":"keep the local or read it once at the start of the next statement"}}
{"result":{"local":"text","at":"lib/tea_label.rb:3","edits":0,"blockers":1,"verdict":"refused"}}
```

Keep the local to return the mutated string. Even one read inside a block can run several times.

A method argument also starts as one object. In a copy of the shop with string freezing disabled in `lib/ticket.rb`, `Ticket#pair(a, b)` returns `a.equal?(a)` and `run` calls `pair("tea", "jam")`. Inlining the two reads would compare two distinct strings. Running `tydy inline 'Ticket#pair' --write --checker steep` leaves the method in place.

```jsonl
{"blocker":{"path":"lib/ticket.rb","line":7,"reason":"inlining argument 1 may create a different string at each read","fix":"assign the string to a fresh local before the call"}}
{"result":{"method":"::Ticket#pair","calls":0,"blockers":1,"verdict":"refused"}}
```

Here `saved = "tea"` followed by `pair(saved, "jam")` keeps both reads on the same object after inlining.

The local's name matters inside a block. In a shop copy, `Ticket#pair(a)` returns `["jam"].map { |name| a }.first || ""`. The caller sets `name = "tea"` and calls `pair(name)`. Substituting `name` would read the block parameter and return `"jam"`. Running `tydy inline 'Ticket#pair' --write --checker steep` reports this risk.

```jsonl
{"blocker":{"path":"lib/ticket.rb","line":7,"reason":"a block in the method could capture name","fix":"pass a fresh local that the block does not bind"}}
{"result":{"method":"::Ticket#pair","calls":0,"blockers":1,"verdict":"refused"}}
```

In this example, rename the block parameter to `item` or pass a fresh local named `saved`. Keep that local unchanged if a block can run later. A method that writes its parameter from a block can also change a caller's variable after inlining. Keep the method in that case.

Capture can work in the opposite direction. In a copy of the shop, `Ticket#pair(a)` uses `name + a` to call a method returning `"jam"`. The caller sets `name = "tea"` before `pair("!")`. Copying the body would read the local instead of calling the method. Running `tydy inline 'Ticket#pair' --write --checker steep` reports the affected caller.

```jsonl
{"blocker":{"path":"lib/ticket.rb","line":10,"reason":"the bare call to name may become a local variable read","fix":"write name() explicitly in the method before inlining"}}
{"result":{"method":"::Ticket#pair","calls":0,"blockers":1,"verdict":"refused"}}
```

If the method calls `show(name:)` and that shorthand invokes `name`, write `show(name: name())` to preserve both the keyword and the call.

When `name` is a parameter, the same shorthand supplies the parameter's value under the key `name`. In a copy of the shop, `Ticket#pair(name)` calls `show(name:)`. The caller passes a local named `label`. The method `show(data = "jam", name: "none")` accepts either a positional argument or a keyword. Only the keyword selects the right value.

Running `tydy inline 'Ticket#pair' --write --checker steep` produces this call edit and result.

```jsonl
{"edit":{"path":"lib/ticket.rb","line":10,"kind":"call","text":"show(name: label)"}}
{"result":{"method":"::Ticket#pair","calls":1,"blockers":0,"verdict":"written","proof":"checked","command":"tydy inline ::Ticket#pair"}}
```

Check the key in the diff. Both `inline` and `inline-local` expand shorthand for a hash entry such as `{name:}` in the same way.

A string written in a method body also takes on the caller's file directives when copied there. In a copy of the shop, `Tea#title` returns `"Tea"` with freezing disabled. In `lib/ticket.rb`, which enables freezing, `Ticket#run(tea)` calls `tea.title`. Running `tydy inline 'Tea#title' --write --checker steep` refuses to turn the mutable result into a frozen one.

```jsonl
{"blocker":{"path":"lib/ticket.rb","line":1,"reason":"inlining in lib/ticket.rb would not preserve a string literal","fix":"keep the method or match the string freezing and encoding of its source file"}}
{"result":{"method":"::Tea#title","calls":0,"blockers":1,"verdict":"refused"}}
```

Keep the method if other literals in the two files need different directives. Check every caller, including files where the encoding differs even for ASCII text.

For string constants, a comment mentioning `frozen_string_literal: true` after the class starts does not freeze the literal. Place a real directive before the first Ruby statement. The encoding must also agree across every file receiving the literal.

In a copy of the shop, `Tea::NAME` is the frozen UTF-8 string `"Tea"`. A menu file with `# encoding: binary` reads it twice. Even with freezing enabled in both files, `tydy inline-constant Tea::NAME --write --checker steep` refuses to change its encoding.

```jsonl
{"blocker":{"path":"lib/menu.rb","line":1,"reason":"inlining in lib/menu.rb would not preserve the frozen string literal","fix":"keep the constant or match the string freezing and encoding of its source file"}}
{"result":{"constant":"::Tea::NAME","edits":0,"blockers":1,"verdict":"refused"}}
```

When removing a constant declaration, both commands check that it occupies its own RBS lines. In a fresh copy of the shop add `class Tea` with `NUM = 3` to `lib/tea.rb` and declare `KEEP: Integer NUM: Integer` together on line 2 of `sig/tea.rbs` inside that class. Running `tydy inline-constant Tea::NUM --write --checker steep` leaves both declarations intact.

```jsonl
{"blocker":{"path":"sig/tea.rbs","line":2,"reason":"the RBS declaration of ::Tea::NUM shares its line with other text","fix":"put the declaration on a line of its own"}}
{"result":{"constant":"::Tea::NUM","edits":0,"blockers":1,"verdict":"refused"}}
```

Put documentation before the annotations it describes. In a fresh shop copy add `class Tea` with `NUM = 3` to `lib/tea.rb`. In `sig/tea.rbs`, put `class Tea`, `%a{unit}`, `# separate`, `NUM: Integer` and `end` on five lines. The parser leaves this comment unattached. Running `tydy inline-constant Tea::NUM --write --checker steep` preserves it.

```jsonl
{"blocker":{"path":"sig/tea.rbs","line":4,"reason":"the RBS metadata for ::Tea::NUM has no separate, contiguous range","fix":"place its comment and annotations directly above the declaration"}}
{"result":{"constant":"::Tea::NUM","edits":0,"blockers":1,"verdict":"refused"}}
```

For an insertion, check the last line of the destination header too. In a fresh shop copy, `lib/tea.rb` contains `class Tea`, `def value = 3` and `end` on three lines. In `sig/tea.rbs`, write `class Tea %a{ticket}`, `def value: () -> Integer` and `end`. The annotation belongs to `value`. Running `tydy extract-constant lib/tea.rb:2 3 NUM --write --checker steep` leaves it there.

```jsonl
{"blocker":{"path":"sig/tea.rbs","line":1,"reason":"the RBS header of ::Tea shares its line with other code","fix":"put the body and its annotations on separate lines after the header"}}
{"result":{"constant":"::Tea::NUM","at":"lib/tea.rb:2","edits":0,"blockers":1,"verdict":"refused"}}
```

When deleting a class, check for unattached comments among its RBS annotations. In a fresh shop copy define empty classes `Gone` and `Kept` in `lib/items.rb`. In `sig/items.rbs` declare both classes with `%a{gone}` on line 1 and `# separate` on line 2 before `class Gone` on line 3. Running `tydy delete-class Gone --write --checker steep` refuses to take the unattached comment.

```jsonl
{"blocker":{"path":"sig/items.rbs","line":3,"reason":"the RBS metadata for ::Gone has no separate, contiguous range","fix":"place its comment and annotations directly above the declaration"}}
{"result":{"class":"::Gone","edits":0,"blockers":1,"verdict":"refused"}}
```

Check the imports in surviving RBS files too. In a fresh shop copy, define `Lib::Gone` and `Lib::Other` inside `module Lib`, followed by a top-level `Gone`, in both `lib/items.rb` and `sig/items.rbs`. Add `class Kept` with `def value = nil` to the Ruby file. In `sig/consumer.rbs` put `use Lib::Gone as Saved` on the first line, then declare `Kept` with `def value: () -> ::Gone?`. Running `tydy delete-class Lib::Gone --write --checker steep` detects the explicit import even though the method uses the top-level class.

```jsonl
{"blocker":{"path":"sig/consumer.rbs","line":1,"reason":"an RBS use directive names ::Lib::Gone","fix":"remove or change the import first"}}
{"result":{"class":"::Lib::Gone","edits":0,"removes":0,"blockers":1,"verdict":"refused"}}
```

For a rename in the same fixture, change the return type of `Kept#value` to `Saved?`. Running `tydy class Lib::Gone New --write --checker steep` lists two proposed edits but leaves all files unchanged.

```jsonl
{"edit":{"path":"sig/items.rbs","line":2,"kind":"signature","text":"New"}}
{"edit":{"path":"lib/items.rb","line":2,"kind":"reference","text":"New"}}
{"blocker":{"path":"sig/consumer.rbs","line":1,"reason":"an RBS use directive names ::Lib::Gone","fix":"remove or change the import first"}}
{"result":{"class":"::Lib::Gone","edits":2,"moves":0,"blockers":1,"verdict":"refused"}}
```

Replace the first line with `use Lib::Other as New` and `use Lib::*` on separate lines and change the return type to `New?`. Run the same rename. The wildcard would start exporting `New` and hide the alias. The qualified reference keeps the original type.

```jsonl
{"edit":{"path":"sig/consumer.rbs","line":4,"kind":"signature","text":"::Lib::Other"}}
{"edit":{"path":"sig/items.rbs","line":2,"kind":"signature","text":"New"}}
{"edit":{"path":"lib/items.rb","line":2,"kind":"reference","text":"New"}}
{"result":{"class":"::Lib::Gone","edits":3,"moves":0,"blockers":0,"verdict":"written","proof":"proven","command":"tydy class Lib::Gone New"}}
```

For a check without imports, return to the original fixture with `Lib::Gone`. In `sig/consumer.rbs` write `class Kept`, `  def value: [X < Lib::Gone] () -> X?` and `end` on separate lines. The type parameter bound still needs the class. Run `tydy delete-class Lib::Gone --write --checker steep` first.

```jsonl
{"blocker":{"path":"sig/consumer.rbs","line":2,"reason":"the RBS names ::Lib::Gone","fix":"remove the type first"}}
{"result":{"class":"::Lib::Gone","edits":0,"removes":0,"blockers":1,"verdict":"refused"}}
```

Running `tydy class Lib::Gone New --write --checker steep` updates the bound.

```jsonl
{"edit":{"path":"sig/consumer.rbs","line":2,"kind":"signature","text":"New"}}
{"edit":{"path":"sig/items.rbs","line":2,"kind":"signature","text":"New"}}
{"edit":{"path":"lib/items.rb","line":2,"kind":"reference","text":"New"}}
{"result":{"class":"::Lib::Gone","edits":3,"moves":0,"blockers":0,"verdict":"written","proof":"proven","command":"tydy class Lib::Gone New"}}
```

A declaration can also refer to a class on the left of an alias. In a fresh shop copy, define empty `Lib::Gone` and `Lib::Other` classes in `module Lib` followed by a top-level `Gone` in both `lib/items.rb` and `sig/items.rbs`. Write `class Lib::Gone::A = Object` in `sig/consumer.rbs`. Running `tydy delete-class Lib::Gone --write --checker steep` finds that `A` needs its owner.

```jsonl
{"blocker":{"path":"sig/consumer.rbs","line":1,"reason":"the RBS names ::Lib::Gone","fix":"remove the type first"}}
{"result":{"class":"::Lib::Gone","edits":0,"removes":0,"blockers":1,"verdict":"refused"}}
```

Running `tydy class Lib::Gone New --write --checker steep` changes the alias to `class Lib::New::A = Object`.

```jsonl
{"edit":{"path":"sig/consumer.rbs","line":1,"kind":"signature","text":"New"}}
{"edit":{"path":"sig/items.rbs","line":2,"kind":"signature","text":"New"}}
{"edit":{"path":"lib/items.rb","line":2,"kind":"reference","text":"New"}}
{"result":{"class":"::Lib::Gone","edits":3,"moves":0,"blockers":0,"verdict":"written","proof":"proven","command":"tydy class Lib::Gone New"}}
```

To check for alias capture, start again with `Lib::Gone`, `Lib::Other` and `::Gone` in the shop copy. In `lib/items.rb` reopen `module Lib` and add `class Kept` with `def value = nil`. In `sig/consumer.rbs`, put `class New = Object`, `module Lib`, `  class Kept`, `    def value: () -> New?`, `  end` and `end` on separate lines. Running `tydy class Lib::Gone New --write --checker steep` qualifies the reference on line 4 so it still names the alias.

```jsonl
{"edit":{"path":"sig/consumer.rbs","line":4,"kind":"signature","text":"::New"}}
{"edit":{"path":"sig/items.rbs","line":2,"kind":"signature","text":"New"}}
{"edit":{"path":"lib/items.rb","line":2,"kind":"reference","text":"New"}}
{"result":{"class":"::Lib::Gone","edits":3,"moves":0,"blockers":0,"verdict":"written","proof":"proven","command":"tydy class Lib::Gone New"}}
```

From the same original files, change the first line of `sig/consumer.rbs` to `class Lib::New = Object`. The alias itself occupies the destination. The same command leaves the files intact.

```jsonl
{"blocker":{"path":"","line":0,"reason":"::Lib::New is already an RBS alias","fix":"choose another name"}}
{"result":{"class":"::Lib::Gone","edits":0,"moves":0,"blockers":1,"verdict":"refused"}}
```

A type parameter can also capture the new name. Return to the shop fixture with `Lib::Gone`, `Lib::Other`, `::Gone` and `Lib::Kept#value` returning nil. In `sig/consumer.rbs`, write `module Lib`, `  class Kept`, `    def value: () -> Gone? | [New] () -> Gone?` and two closing `end` lines. Running `tydy class Lib::Gone New --write --checker steep` qualifies only the second overload. A bare `New` there would refer to the method's type parameter.

```jsonl
{"edit":{"path":"sig/consumer.rbs","line":3,"kind":"signature","text":"New"}}
{"edit":{"path":"sig/consumer.rbs","line":3,"kind":"signature","text":"::Lib::New"}}
{"edit":{"path":"sig/items.rbs","line":2,"kind":"signature","text":"New"}}
{"edit":{"path":"lib/items.rb","line":2,"kind":"reference","text":"New"}}
{"result":{"class":"::Lib::Gone","edits":4,"moves":0,"blockers":0,"verdict":"written","proof":"proven","command":"tydy class Lib::Gone New"}}
```

A method parameter rename can change the generated constructor. In a fresh shop copy, add `class Pair` with an empty `def initialize(a,b)` in `lib/items.rb`. Put these three lines in `sig/items.rbs`.

```rbs
class Pair[A]
  def initialize: [A, B < A] (A, B) -> void
end
```

Run `tydy rename-type-param sig/items.rbs:2:20 P --write`. RBS 4.3.0 builds the old `Pair.new` with the first parameter as the upper bound of `B`. The proposed edit would switch it to the second parameter. The command lists the planned edits and leaves the file unchanged.

```jsonl
{"edit":{"path":"sig/items.rbs","line":2,"column":20,"kind":"type parameter","text":"P"}}
{"edit":{"path":"sig/items.rbs","line":2,"column":27,"kind":"reference","text":"P"}}
{"edit":{"path":"sig/items.rbs","line":2,"column":31,"kind":"reference","text":"P"}}
{"blocker":{"path":"sig/items.rbs","line":2,"reason":"renaming A changes a bound in ::Pair.new","fix":"keep the parameter name or declare the constructor explicitly"}}
{"result":{"at":"sig/items.rbs:2:20","to":"P","edits":3,"blockers":1,"verdict":"refused"}}
```

In a fresh shop copy, put these declarations in `sig/items.rbs`.

```rbs
type tea = Integer
module Lib
  type tea = String
  type cup[X > tea] = X
  class Kept
    def value: [X < tea] () -> X?
  end
end
```

Put the corresponding method annotation in `lib/items.rb` so rbs-inline can regenerate the bound.

```ruby
# rbs_inline: enabled
module Lib
  class Kept
    #: [X < tea] () -> X?
    def value = nil
  end
end
```

Running `tydy inline-type Lib::tea --write` expands both bounds and the annotation. A leftover `tea` would resolve to the root alias for Integer.

```jsonl
{"edit":{"path":"sig/items.rbs","line":4,"kind":"signature","text":"(::String)"}}
{"edit":{"path":"sig/items.rbs","line":6,"kind":"signature","text":"(::String)"}}
{"edit":{"path":"lib/items.rb","line":4,"kind":"comment","text":"(::String)"}}
{"edit":{"path":"sig/items.rbs","line":3,"kind":"definition","text":""}}
{"result":{"type":"Lib::tea","edits":4,"blockers":0,"verdict":"written","proof":"checked","command":"tydy inline-type Lib::tea"}}
```

Start again from the original files and replace the annotation in `lib/items.rb` with these two lines.

```ruby
    #: [X <
    #   tea] () -> X?
```

Run `tydy inline-type Lib::tea --write` again. The comment edit now lands on line 5. It preserves both comment markers and the indentation.

```jsonl
{"edit":{"path":"sig/items.rbs","line":4,"kind":"signature","text":"(::String)"}}
{"edit":{"path":"sig/items.rbs","line":6,"kind":"signature","text":"(::String)"}}
{"edit":{"path":"lib/items.rb","line":5,"kind":"comment","text":"(::String)"}}
{"edit":{"path":"sig/items.rbs","line":3,"kind":"definition","text":""}}
{"result":{"type":"Lib::tea","edits":4,"blockers":0,"verdict":"written","proof":"checked","command":"tydy inline-type Lib::tea"}}
```

Start again with a fresh shop copy. In `sig/items.rbs` define two aliases named `tea`. The method uses the nested one.

```rbs
type tea = Integer
module Lib
  type tea = String
  type other = Symbol
  type menu = tea
end
class Kept
  def value: () -> ::Lib::tea?
end
```

In `lib/items.rb`, use a wildcard to bring the nested alias into scope.

```ruby
# rbs_inline: enabled
# @rbs use Lib::*
class Kept
  # @rbs return: tea?
  def value = nil
end
```

Run `tydy inline-type Lib::tea --write`. The annotation becomes `# @rbs return: (::String)?` so regeneration does not select the root alias.

```jsonl
{"edit":{"path":"sig/items.rbs","line":5,"kind":"signature","text":"(::String)"}}
{"edit":{"path":"sig/items.rbs","line":8,"kind":"signature","text":"(::String)"}}
{"edit":{"path":"lib/items.rb","line":4,"kind":"comment","text":"(::String)"}}
{"edit":{"path":"sig/items.rbs","line":3,"kind":"definition","text":""}}
{"result":{"type":"Lib::tea","edits":4,"blockers":0,"verdict":"written","proof":"checked","command":"tydy inline-type Lib::tea"}}
```

Remove any direct `# @rbs use Lib::tea` before deleting the alias. If an inline import could affect a trailing `#:` assertion or `# @type var`, qualify the type in that comment first. Steep may resolve those names independently.

For a handwritten import, start a fresh copy with the same first six lines in `sig/items.rbs`. Put `class Kept`, `  def value = nil` and `end` on separate lines in `lib/items.rb`. Add `sig/consumer.rbs`.

```rbs
use Lib::*
class Kept
  def value: () -> tea?
end
```

Run `tydy inline-type Lib::tea --write`. The wildcard stays in place. A direct `use Lib::tea` would need to be removed or changed first, even if a later import supplied another meaning for `tea`.

```jsonl
{"edit":{"path":"sig/consumer.rbs","line":3,"kind":"signature","text":"(::String)"}}
{"edit":{"path":"sig/items.rbs","line":5,"kind":"signature","text":"(::String)"}}
{"edit":{"path":"sig/items.rbs","line":3,"kind":"definition","text":""}}
{"result":{"type":"Lib::tea","edits":3,"blockers":0,"verdict":"written","proof":"checked","command":"tydy inline-type Lib::tea"}}
```

The alias can span several lines. Start another fresh copy with the same `lib/items.rb` and `sig/consumer.rbs`, and put this declaration in `sig/items.rbs`.

```rbs
module Lib
  type tea = String
           | Integer
end
```

Run `tydy inline-type Lib::tea --write`. The definition edit removes both lines. Embedded comments and declarations sharing either edge of the span require a manual edit first.

```jsonl
{"edit":{"path":"sig/consumer.rbs","line":3,"kind":"signature","text":"(::String | ::Integer)"}}
{"edit":{"path":"sig/items.rbs","line":2,"kind":"definition","text":""}}
{"result":{"type":"Lib::tea","edits":2,"blockers":0,"verdict":"written","proof":"checked","command":"tydy inline-type Lib::tea"}}
```

For a rename through a wildcard import, put `type state = :open | :done` and
`def show: (state) -> state` inside `class Box` in `sig/box.rbs`.
Define `Box#show` to return its argument in Ruby, and add `sig/menu.rbs`.

```rbs
use Box::*
type state = Integer
type menu = [state, ::state]
```

Run `tydy rename-type Box::state status --write`. The unqualified reference
in the tuple follows the renamed alias and the root reference stays intact.

```jsonl
{"edit":{"path":"sig/box.rbs","line":2,"kind":"definition","text":"status"}}
{"edit":{"path":"sig/box.rbs","line":3,"kind":"signature","text":"status"}}
{"edit":{"path":"sig/box.rbs","line":3,"kind":"signature","text":"status"}}
{"edit":{"path":"sig/menu.rbs","line":3,"kind":"signature","text":"status"}}
{"result":{"type":"Box::state","to":"status","edits":4,"blockers":0,"verdict":"written","proof":"checked","command":"tydy rename-type Box::state status"}}
```

With the same `Box` declaration in a fresh copy, replace `sig/menu.rbs` with
a direct import and a reference to its local name.

```rbs
use Box::state
type featured = state
```

The same rename writes `use Box::status as state` and keeps
`type featured = state`. An existing `as` key stays as written too.
An import in a library that the command cannot change still blocks the rename.

```jsonl
{"edit":{"path":"sig/box.rbs","line":2,"kind":"definition","text":"status"}}
{"edit":{"path":"sig/box.rbs","line":3,"kind":"signature","text":"status"}}
{"edit":{"path":"sig/box.rbs","line":3,"kind":"signature","text":"status"}}
{"edit":{"path":"sig/menu.rbs","line":1,"kind":"signature","text":"status as state"}}
{"result":{"type":"Box::state","to":"status","edits":4,"blockers":0,"verdict":"written","proof":"checked","command":"tydy rename-type Box::state status"}}
```

For extraction from a signature with imports and a superclass, put the following in `sig/catalog.rbs` and define `class CatalogParser < Object` with `def process(_input) = nil` in `lib/catalog.rb`.

```rbs
use DataTools::Node as Input
module DataTools
  class Node
  end
end
class CatalogParser < Object
  def process: (Input | String) -> nil
end
```

Run `tydy extract-type sig/catalog.rbs:7:17 body_node --write`. The signature edit uses the fully qualified alias and the declaration uses the resolved branch names. Run `tydy inline-type CatalogParser::body_node --write` to restore the union in qualified form. Keep the class header separate from its members and choose a fresh alias spelling.

```jsonl
{"edit":{"path":"sig/catalog.rbs","line":7,"kind":"signature","text":"::CatalogParser::body_node"}}
{"edit":{"path":"sig/catalog.rbs","line":7,"kind":"definition","text":"  type body_node = ::DataTools::Node | ::String\n"}}
{"result":{"type":"body_node","edits":2,"blockers":0,"verdict":"written","proof":"checked","command":"tydy extract-type sig/catalog.rbs:7:17 body_node"}}
```

To name a type spanning several lines, put this signature in a fresh `sig/catalog.rbs`. Define the corresponding Ruby method with `def process = ["# tea", []]`.

```rbs
class CatalogParser
  def process: () -> [
    "# tea",
    Array[String | Integer]
  ] # Keep this.
end
```

Run `tydy extract-type sig/catalog.rbs:2:22 annotation_result --write`. The hash inside the string literal stays in the tuple, and the trailing comment stays with the method. Move any comments inside the selected type before extracting it.

```jsonl
{"edit":{"path":"sig/catalog.rbs","line":2,"kind":"signature","text":"annotation_result"}}
{"edit":{"path":"sig/catalog.rbs","line":2,"kind":"definition","text":"  type annotation_result = [ \"# tea\", ::Array[::String | ::Integer] ]\n"}}
{"result":{"type":"annotation_result","edits":2,"blockers":0,"verdict":"written","proof":"checked","command":"tydy extract-type sig/catalog.rbs:2:22 annotation_result"}}
```

Steep also accepts explicit type arguments after a call. In a fresh shop copy put the following code in `lib/items.rb`.

```ruby
module Lib
  class Kept
    def pick = nil
    def value
      pick() # $ tea, ::tea
    end
  end
end
```

Declare the two aliases in `sig/items.rbs`.

```rbs
type tea = Integer
module Lib
  type tea = String
  type menu = tea
  class Kept
    def pick: [A,B] () -> nil
    def value: () -> nil
  end
end
```

Run `tydy inline-type Lib::tea --write`. Steep reads both arguments from `# $ ::String, ::tea`. Parenthesizing the first one would hide the second in Steep 2.1.0.

```jsonl
{"edit":{"path":"sig/items.rbs","line":4,"kind":"signature","text":"(::String)"}}
{"edit":{"path":"lib/items.rb","line":5,"kind":"comment","text":"::String"}}
{"edit":{"path":"sig/items.rbs","line":3,"kind":"definition","text":""}}
{"result":{"type":"Lib::tea","edits":3,"blockers":0,"verdict":"written","proof":"checked","command":"tydy inline-type Lib::tea"}}
```

If tydy cannot parse the entire argument list, spell out each argument on the call's line. Expand references in type comments before using `rename-type`.

Steep associates the comment with the line of the call's selector.
A comment after a closing `end` can still belong to a call inside
the closed namespace. If the line also contains a call from another
namespace and the calls disagree on the alias, move each call to its own line. For example, a line
ending in `pick(); end; end; end; sink() # $ tea` can report:

```jsonl
{"blocker":{"path":"lib/items.rb","line":5,"reason":"more than one namespace can bind the explicit type arguments","fix":"move the checked call to a separate line"}}
{"result":{"type":"Lib::tea","edits":1,"blockers":1,"verdict":"refused"}}
```

Steep skips an explicit type comment on a call in heredoc interpolation
when that line lies beyond the heredoc opener. `inline-type` keeps the
comment bytes. In an ordinary quoted interpolation the same comment
can be active and require updating.

For checked Ruby files, `inline-type` follows the calls that Steep
actually attaches to each comment. For example, it keeps a comment on
an interior argument to a multiline `Data.define` call when Steep
skips it. A comment on the factory's own selector or a trailing type
assertion can make that interior argument active. The final check
compares the attachment sites before and after the edit.
When a possible argument follows a CRLF line ending, Steep's
comment offsets can differ from those in the original file.
`inline-type` refuses when such a comment could refer to the
alias. Keep the alias or convert the source to LF.

In a CRLF copy with `pick() # $ tea` on line 4 of `lib/ticket.rb`,
`tydy inline-type Lib::tea --write --checker steep` reports the refused edit.

```jsonl
{"edit":{"path":"sig/ticket.rbs","line":4,"kind":"signature","text":"(::String)"}}
{"blocker":{"path":"lib/ticket.rb","line":4,"reason":"cannot verify explicit type arguments after a CRLF line ending","fix":"keep the alias or convert the source file to LF"}}
{"result":{"type":"Lib::tea","edits":1,"blockers":1,"verdict":"refused"}}
```

An explicit type argument can name an alias inside a class reopened
through a module alias. In a copy with `class Names::Kept` and the
RBS directive `module Names = Lib`, run
`tydy inline-type Lib::Kept::tea --write`.

```jsonl
{"edit":{"path":"lib/items.rb","line":8,"kind":"comment","text":"::Symbol"}}
{"edit":{"path":"sig/items.rbs","line":4,"kind":"definition","text":""}}
{"result":{"type":"Lib::Kept::tea","edits":2,"blockers":0,"verdict":"written","proof":"checked","command":"tydy inline-type Lib::Kept::tea"}}
```

If the call receiving the symbol proc has no type, correct its receiver first.
For example, when `items` is untyped and the argument of `items.map(&:title)`
appears on its own line, Scarp gives this blocker for `tydy rename Shelf#title heading`.

```json
{"blocker":{"path":"lib/desk.rb","line":7,"reason":"&:title calls the method by name","fix":"the call of map is untyped, so what it yields is not known: the parameter items of ::Desk#read is untyped in its signature: give it a type"}}
```

An included RBS interface can hide the module that supplies the Ruby method.
For example, if Shelf includes Label and then _Record in RBS, both declare
`title`, and only Label supplies the Ruby body, `items.map(&:title)` on
`Array[Shelf]` can call Label. In the interface dispatch fixture,
`tydy rename Label#title heading --strict --write --checker scarp` exits 1.
The first blocker is

```json
{"blocker":{"path":"lib/desk.rb","line":9,"reason":"&:title calls the method by name","fix":"run tydy block lib/desk.rb:9 title, which writes the block out so the type checker sees the call"}}
```

Expanding the block makes the interface call visible. Check which class
implements it before renaming.

Use the method name already in the symbol proc. In the shop fixture, `tydy block lib/shop.rb:295 item --write --checker steep` exits 1 without edits.

```json
{"blocker":{"path":"lib/shop.rb","line":295,"reason":"no &:item on line 295","fix":"for &:size, pass size as the method name"}}
{"result":{"block":"item","at":"lib/shop.rb:295","edits":0,"blockers":1,"verdict":"refused"}}
```

The checker may know a block takes one argument while its type is still unknown. In a shop copy, change the signature of `Basket#sizes` to `(Array[untyped] names) -> Array[untyped]`. Running `tydy block lib/shop.rb:295 size --write --checker steep` restores the file and exits 3 with these last two records.

```json
{"difference":{"key":"untyped call","before":4,"after":5}}
{"result":{"block":"size","at":"lib/shop.rb:295","edits":1,"blockers":0,"fix":"check the type yielded to the block before calling size on it","verdict":"not the same, put back","differences":1}}
```

With a parenthesized call, `tydy block FILE:LINE NAME` can keep
a comment before the symbol argument. A comment inside the
symbol argument needs its own line outside that argument. A
trailing type comment shared with a separate call also needs a
separate line. These two inputs produce the following refusals.

```jsonl
{"blocker":{"path":"lib/items.rb","line":3,"reason":"the symbol argument contains a comment","fix":"put the comment outside the symbol argument"}}
{"result":{"block":"size","at":"lib/items.rb:3","edits":0,"blockers":1,"verdict":"refused"}}
{"blocker":{"path":"lib/items.rb","line":4,"reason":"an explicit type argument on the closing line may belong to another call","fix":"put that call and its type argument on a separate line"}}
{"result":{"block":"size","at":"lib/items.rb:4","edits":0,"blockers":1,"verdict":"refused"}}
```

`inline-local` checks whether substituting a value would change a
`# $` comment's attachment. For example, replacing the local read
in `saved # $ String` with `pick()` would activate the comment.
In `use(saved) # $ String`, a single-line replacement of the
argument keeps the annotation on the outer call. A multiline
replacement can move the comment to another line and is refused.

To reverse an extraction that carried a type argument, point
`inline-local` at the generated assignment. It can move the call
and the comment back to a direct positional argument on its own
line in the same method. The file needs LF endings, since Steep
and Scarp can read a CRLF type argument differently.

The same inverse works when the extracted value carries a
trailing `#:` type assertion. Inlining can restore an array
or call with its assertion on the original positional argument
line. An assertion already on the local read can give a different
hint to the replacement, so `inline-local` keeps that assignment in place.

In an LF copy of `lib/tray.rb`, run
`tydy extract-local lib/tray.rb:6 'pick()' saved --write --checker steep`
to create the assignment on line 5. Then
`tydy inline-local lib/tray.rb:5 --write --checker steep`
restores the original source.

```jsonl
{"edit":{"path":"lib/tray.rb","line":7,"kind":"read","text":"pick() # $ String"}}
{"edit":{"path":"lib/tray.rb","line":5,"kind":"assignment","text":""}}
{"result":{"local":"saved","at":"lib/tray.rb:5","edits":2,"blockers":0,"verdict":"written","proof":"checked","command":"tydy inline-local lib/tray.rb:5"}}
```

An explicit block can reach a protected method that a symbol
proc cannot reach. For example, give `Probe` a
`protected def value = :protected` and a public
`def values = [self].map(&:value)`. With a public `value`
declaration in RBS, running `tydy block lib/items.rb:4 value --write --checker steep`
produces this refusal.

```jsonl
{"blocker":{"path":"lib/items.rb","line":4,"reason":"value can be protected at lib/items.rb:2","fix":"keep the symbol proc or use a public method"}}
{"result":{"block":"value","at":"lib/items.rb:4","edits":0,"blockers":1,"verdict":"refused"}}
```

Ruby gives an alias the source method's visibility at the time of
the alias. For example, a class can declare `protected def source`
on line 2, use `alias earlier source` and
`alias_method :measure, "earlier"`, and then make only `source`
public. With a call to `map(&:measure)` on line 7, running
`tydy block lib/items.rb:7 measure --write --checker steep` gives
this refusal.

```jsonl
{"blocker":{"path":"lib/items.rb","line":7,"reason":"measure can be protected at lib/items.rb:2","fix":"keep the symbol proc or use a public method"}}
{"result":{"block":"measure","at":"lib/items.rb:7","edits":0,"blockers":1,"verdict":"refused"}}
```

A project can override the conversion of a symbol into a block.
For example, start `lib/items.rb` with `module Extras` and
`Symbol.class_eval { def to_proc = ->(*) { 0 } }`. Close the module on line 3. Put a
`names.map(&:size)` call in `Basket#sizes` on line 7. Give it the
RBS method type `(Array[String]) -> Array[Integer]`.
Running `tydy block lib/items.rb:7 size --write --checker steep`
produces the following refusal.

```jsonl
{"blocker":{"path":"lib/items.rb","line":7,"reason":"Symbol#to_proc may change at lib/items.rb:2","fix":"keep the symbol proc or check the override before expanding it"}}
{"result":{"block":"size","at":"lib/items.rb:7","edits":0,"blockers":1,"verdict":"refused"}}
```

The same check protects a rename. A project can define
`Symbol#to_proc` as `def to_proc = ->(*) { to_s }`. Then
`items.map(&:title)` on one item returns `["title"]` even when
`Shelf#title` returns `"tea"`. In a small project with the call on line 6
and the override on line 10 of `lib/desk.rb`, running
`tydy rename 'Shelf#title' heading --strict --write --checker scarp`
leaves the spelling alone.

```jsonl
{"blocker":{"path":"lib/desk.rb","line":6,"reason":"Symbol#to_proc may change at lib/desk.rb:10","fix":"check the symbol conversion before renaming this method"}}
{"result":{"method":"::Shelf#title","to":"heading","family":["::Shelf#title"],"edits":2,"elsewhere":0,"blockers":1,"assumptions":0,"verdict":"refused"}}
```

A call can also start working after the rename. Without the override,
suppose `items.map(&:heading)` rescues `NoMethodError` and returns `[]`.
When the element type is unknown, the checker can miss the change to
`["tea"]`. The same rename command refuses before writing.

```jsonl
{"blocker":{"path":"lib/desk.rb","line":6,"reason":"&:heading can start calling the renamed method","fix":"choose another destination or check the symbol proc by hand"}}
```

A symbol can also reach a block through a local. With `x = :title; items.map(&x)` on line 7, `tydy rename Shelf#title heading --write` refuses even without `--strict`. The assignment can also supply data elsewhere.

```json
{"blocker":{"path":"lib/desk.rb","line":7,"reason":"the block argument can pass :title as a method name","fix":"check where the symbol is used as data and write the method call in an explicit block"}}
```

In a copy of the shop, add `class TeaHolder` with `BASE = "Tea"` and a matching `BASE: String` declaration. Add an empty `TeaShelf` class to Ruby and RBS. Only `lib/tea_shelf.rb` begins with `# frozen_string_literal: true`. Running `tydy move-constant TeaHolder::BASE TeaShelf --write --checker steep` would turn a mutable string into a frozen one.

```jsonl
{"blocker":{"path":"lib/tea_shelf.rb","line":2,"reason":"moving BASE could change the string's contents, encoding or frozen state","fix":"keep the constant here or match the file directives and literal indentation"}}
{"result":{"constant":"::TeaHolder::BASE","to":"::TeaShelf::BASE","edits":0,"blockers":1,"verdict":"refused"}}
```

Keep the constant where it is if changing the directive would affect other strings. When both files produce the same mutable string, moving it preserves sharing.

In a fresh shop copy put both classes in `lib/tea_holder.rb`, with `TeaHolder` first and `COPY = BASE` on line 3 after the assignment. Declare `COPY: String` too. Running `tydy move-constant TeaHolder::BASE TeaShelf --write --checker steep` would read `TeaShelf::BASE` while the file is still defining `TeaHolder`.

```jsonl
{"blocker":{"path":"lib/tea_holder.rb","line":3,"reason":"this read may run before ::TeaShelf::BASE is set","fix":"define ::TeaShelf earlier or keep the constant here"}}
{"result":{"constant":"::TeaHolder::BASE","to":"::TeaShelf::BASE","edits":0,"blockers":1,"verdict":"refused"}}
```

A method defined earlier in the file can still read the constant after loading. Check the emitted assumption against calls made during initialization.

When a sibling constant below `RATE` is queried via `Tea.const_source_location(:OTHER)`, both `move-constant` and `inline-constant` refuse so the observed line does not shift:

```jsonl
{"blocker":{"path":"lib/tea.rb","line":10,"reason":"const_source_location observes OTHER at line 5, which would move to line 6","fix":"keep the source line positions unchanged"}}
{"result":{"constant":"::Tea::RATE","to":"::Jam::RATE","edits":0,"blockers":1,"verdict":"refused"}}
```

A constant path can start with a method call. In a copy of the shop, `CounterLabel#create` assigns `text = provider::VALUE` on line 11, then evaluates `text + text`. The method `provider` counts its calls and returns the class `Product`. Running `tydy inline-local lib/counter_label.rb:11 --write --checker steep` leaves the assignment intact.

```jsonl
{"blocker":{"path":"lib/counter_label.rb","line":11,"reason":"inlining text may repeat or move evaluation of the constant's parent","fix":"keep the local or read it once at the start of the next statement"}}
{"result":{"local":"text","at":"lib/counter_label.rb:11","edits":0,"blockers":1,"verdict":"refused"}}
```

Keep the local when both reads must share one call to `provider`. An inline or extraction must also preserve the order of other calls relative to `provider`.

The same rule applies to arguments. In a copy of the shop, `Ticket#run` calls `pair(left::NAME, right::NAME)`. Each parent appends to a log before returning the class `Tea`. Running `tydy reorder 'Ticket#pair' b,a --write --checker steep` refuses to reverse those events. The three planned edits remain unapplied.

```jsonl
{"blocker":{"path":"lib/ticket.rb","line":18,"reason":"2 arguments run code, and their order may matter","fix":"set them to local variables first"}}
{"result":{"method":"::Ticket#pair","edits":3,"blockers":1,"verdict":"refused"}}
```

Evaluate both paths in the original order into separate locals before retrying. If `right` raises, the call to `left` must still have happened.

A local can also change during a call. In the tea fixture, `name` starts as `"tea"`. The closure `change` sets `name` to `"jam"` and returns a `Tea`. The call `pair(name, change.call)` passes `"tea"`. Both changing the order and making the second argument the receiver would pass `"jam"`.

In a copy of the shop with this fixture added, `tydy reorder 'Ticket#pair' tea,name --write --checker steep` reports the following blocker and result.

```jsonl
{"blocker":{"path":"lib/ticket.rb","line":16,"reason":"an argument runs code that may change what another argument reads","fix":"set the arguments to fresh locals in their original order"}}
{"result":{"method":"::Ticket#pair","edits":3,"blockers":1,"verdict":"refused"}}
```

On the same copy, `tydy move 'Ticket#pair' tea --write --checker steep` also refuses the edit.

```jsonl
{"blocker":{"path":"lib/ticket.rb","line":16,"reason":"evaluating tea first may change what an earlier argument reads","fix":"set the arguments to fresh locals in their original order"}}
{"result":{"method":"::Ticket#pair","to":"::Tea#pair","calls":0,"blockers":1,"verdict":"refused"}}
```

Save `original_name = name` before evaluating `tea = change.call`. Then use `pair(original_name, tea)` and retry the chosen command.

In a copy of the shop fixture where `Report#loose` reads `thing.each { _1.label }`, `tydy rename 'Line#label' name --members --checker steep` reports where the block parameter needs a type.

```json
{"blocker":{"path":"lib/shop.rb","line":56,"reason":"the receiver is untyped, so the call may reach ::Line#label","fix":"the block parameter _1 gets no type from the method that yields it: annotate the block or give that method a signature"}}
```

In a copy of the shop fixture where `Report#loose` reads `@missing.label` instead of `thing.label`, `tydy refs 'Line#label' --members --checker steep` reports this blocker.

```json
{"blocker":{"path":"lib/shop.rb","line":56,"reason":"the receiver is untyped, so the call may reach ::Line#label","fix":"the type is lost at ivar at line 56 in ::Report#loose: declare the instance variable in the class's RBS"}}
```

Check the values assigned to the variable before declaring its type. If the evidence still cannot establish a safe change, report the unresolved site and its consequence. Do not apply the proposed edits piecemeal.

In a copy of the shop fixture, suppose `lib/sample.rb` defines `class Cart` inside `module Sample` and returns `5` on line 4. If only the top-level `Cart` has a signature, `tydy extract-constant lib/sample.rb:4 5 EXTRA --checker steep` stops before editing.

```json
{"blocker":{"path":"lib/sample.rb","line":4,"reason":"the RBS does not know the class the literal is in","fix":"declare the class"}}
{"result":{"constant":"EXTRA","at":"lib/sample.rb:4","edits":0,"blockers":1,"verdict":"refused"}}
```

Declare `Sample` and `Sample::Cart` in RBS before retrying. A move to `Cart` also skips this nested class when looking for the top-level destination.

### Screen RuboCop cops with types

`tydy cop COP [FILE:LINE]` screens `Style/ArrayFirstLast`, `Style/NumericPredicate`, `Performance/Count`, and `Style/HashEachMethods` against the type checker's resolved declarations and a trial type check on an isolated copy, emitting `candidate` and `blocker` records. Pass `--write` to apply the verified candidates and roll back if the post-write type check changes diagnostics or return types.

Running `tydy cop Style/NumericPredicate lib/tydy/source.rb:319` on `tydy` itself reports:

```jsonl
{"candidate":{"path":"lib/tydy/source.rb","line":319,"before":"node.depth > 0","after":"node.depth.positive?","before_decl":"::Integer#>","after_decl":"::Integer#positive?","before_type":"bool","after_type":"bool","assumptions":["runtime receiver is an Integer whose positive? is not redefined"]}}
{"result":{"cop":"Style/NumericPredicate","syntax":1,"candidates":1,"blockers":0,"verdict":"suggested"}}
```

## Verify and record one step

Inspect the diff, including new, moved or removed files. `proven` covers an ordinary method or class/module rename under the reported assumptions. `checked` means the command's comparison passed after writing. It covers all other writes, including `--members`. Exercise behavior the types cannot see, especially dispatch by name, evaluation order and loading.

A move can write a fully qualified RBS type such as `::Cart`. If the project generates signatures, check the source annotations and regenerate with its usual tool, such as `rbs-inline`. Rerun the type checker and relevant tests after each write. Keep behavior changes separate. When committing, use one step per commit, include generated files and record the result's `command` with any project-specific flags needed to reproduce it. The reported command normally omits `--write`.

### Conditional assignments

For `json = locals[:json]` followed by `json ||= Builder.new`, check the type of the input as well as the fallback. A truthy Product can reach `json.price(1)`. With untyped input, `tydy rename 'Product#price' cost --checker steep --write` reports this blocker in a shop example.

```json
{"blocker":{"path":"lib/shop.rb","line":11,"reason":"the receiver is untyped, so the call may reach ::Product#price","fix":"check both values of json: the conditional assignment at line 10 can keep the previous value"}}
```
