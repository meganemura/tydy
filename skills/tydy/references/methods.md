# Find callers before changing an API

Examples show selected JSON Lines from fresh copies of the `shop` fixture with Steep. The two rollback examples use separate projects. Plan each change without `--write` first.

## refs and rename

Use `refs` to find the scope of a method change. A search for `total` alone would also find `Box#total`. The type checker can distinguish the unrelated receiver.

```sh
tydy refs 'Item#total'
```

```jsonl
{"reference":{"path":"lib/shop.rb","line":8,"kind":"def"}}
{"reference":{"path":"lib/shop.rb","line":14,"kind":"def"}}
{"reference":{"path":"lib/shop.rb","line":33,"kind":"call"}}
{"reference":{"path":"sig/shop.rbs","line":4,"kind":"signature"}}
{"reference":{"path":"sig/shop.rbs","line":8,"kind":"signature"}}
{"result":{"method":"::Item#total","family":["::Item#total","::Gift#total"],"references":5,"elsewhere":1,"blockers":0,"assumptions":0,"complete":true}}
```

`references` includes definitions and signatures. Inspect the `reference` records with `kind: call` for direct calls. Look through `family` for overrides and `elsewhere` for same-named calls resolved outside that family. An incomplete result is useful for investigation but leaves possible callers unresolved.

For a rename, give the old owner and just the new method name. Check that the destination name is free throughout the family. The new name may also change a writer or callback. Here the family includes both `Item` and `Gift`.

```sh
tydy rename 'Item#total' price_total --write
```

```jsonl
{"result":{"method":"::Item#total","to":"price_total","family":["::Item#total","::Gift#total"],"edits":5,"elsewhere":1,"blockers":0,"assumptions":0,"verdict":"written","proof":"proven","input":"33d098468ae24ecf75ac4844508a2a1427ff258bd58d17b267383584b74db751","command":"tydy rename ::Item#total price_total"}}
```

For `before_action :check` or another class-body callback, examine whether tydy proposes a callback edit and lists an assumption. A dynamic `send(name)` needs a runtime check. Inspect unchecked Ruby files, templates and library hooks too. A method hiding a Kernel method can affect library code running with this object as `self`.

## When an attribute or one object defines the method

An `attr_reader` names the method and its instance variable together. A rename changes only the method: `attr_reader :price` becomes `def cost = @price`, and the RBS `attr_reader cost (@price): Integer`. Run `tydy rename-ivar` after it when the variable should change too. An `attr_writer` becomes `def cost=(value)`, which sets `@price`. Rename the two halves of an `attr_accessor` in two runs, `Item#price` and then `Item#price=`; the half that is left stays an `attr_reader` or `attr_writer`. A line such as `item.price += 1` calls both by one name and refuses, so write it as `item.price = item.price + 1` first.

`def card.fee`, `class << card`, `card.define_singleton_method(:fee)`, and `card.extend(Extra)` give one object a method that hides the one of its class. They refuse the old and the new name unless the type of `card` is an unrelated class. Rename the object's method by hand first, or type the receiver.

## When a literal names the method

`send(:name)`, `public_send(:name)`, `__send__(:name)` and `method(:name)` are renamed when the checker types their receiver as one class or module and the RBS says the name reaches a method of the family there. An `alias` or `alias_method` in a class of the family, and an RBS `alias` there, are renamed with the method. In the shop fixture, `Dock#load` sends `:weight` to a `Crate`, and `Crate` aliases `heft` to `weight`:

```sh
tydy rename 'Crate#weight' mass --write
```

```jsonl
{"edit":{"path":"lib/crate.rb","line":5,"kind":"def","text":"mass"}}
{"edit":{"path":"lib/crate.rb","line":13,"kind":"alias","text":"mass"}}
{"edit":{"path":"lib/crate.rb","line":24,"kind":"named call","text":"mass"}}
{"edit":{"path":"lib/crate.rb","line":24,"kind":"named call","text":"mass"}}
{"edit":{"path":"lib/crate.rb","line":24,"kind":"named call","text":"mass"}}
{"edit":{"path":"lib/crate.rb","line":24,"kind":"named call","text":"mass"}}
{"edit":{"path":"sig/crate.rbs","line":2,"kind":"signature","text":"mass"}}
{"edit":{"path":"sig/crate.rbs","line":4,"kind":"signature","text":"mass"}}
{"result":{"method":"::Crate#weight","to":"mass","family":["::Crate#weight"],"edits":8,"elsewhere":2,"blockers":0,"assumptions":0,"verdict":"written","proof":"proven","input":"127bf6a9b37c715d97e3c7d7d639fe5bc1e8b718a693e141b65c2cae0347b133","command":"tydy rename ::Crate#weight mass"}}
```

The name in `private_class_method :weight`, `private :weight`, or `private %i[weight heft]` in the body of the class is renamed too, with the kind `visibility`.

A receiver that is untyped, or whose type may be another class with a method of the same name, still blocks. `Dock#stray` sends `:tare` to a `Crate | Barrel` and to an untyped value:

```sh
tydy rename 'Crate#tare' empty
```

```jsonl
{"blocker":{"path":"lib/crate.rb","line":28,"reason":"send(:tare) names the method by a literal","fix":"rename by hand, or call the method directly"}}
{"blocker":{"path":"lib/crate.rb","line":29,"reason":"send(:tare) names the method by a literal","fix":"rename by hand, or call the method directly"}}
```

Give the receiver one class, or call the method directly.

`items.map(&:name)` and Active Support's `item.try(:name)` are renamed too, with the kinds `block symbol` and `named call`. The RBS of `map` on the receiver's type says which classes the name is sent to. A symbol that reaches a method of another class stays as it is. `&:name` still blocks when the block takes more than one value (`inject(&:name)`), or when an element may be nil, is `untyped`, or may be of an unrelated class. Use `tydy block` below there, or give the elements a type.

## When a value is typed only by an interface

A call through `(_Paper paper)` names no class, so it refuses a rename of `Order#total` where another class of the project has a `total` too, and gives `_Paper#total` as the method to rename. Where only `Order` has one, the rename of `Order#total` goes on with the same assumption. Name the interface's method, and the family is every class that the RBS gives all the methods of `_Paper`. In the behind_interface fixture, `Shelf` has a `total` too and no `receipt`, so it stays:

```sh
tydy rename '_Paper#total' amount --write
```

```jsonl
{"edit":{"path":"lib/desk.rb","line":2,"kind":"attr","text":"  def amount = @total"}}
{"edit":{"path":"lib/desk.rb","line":14,"kind":"def","text":"amount"}}
{"edit":{"path":"lib/desk.rb","line":31,"kind":"call","text":"amount"}}
{"edit":{"path":"lib/desk.rb","line":35,"kind":"call","text":"amount"}}
{"edit":{"path":"sig/desk.rbs","line":3,"kind":"signature","text":"amount"}}
{"edit":{"path":"sig/desk.rbs","line":8,"kind":"signature","text":"amount (@total)"}}
{"edit":{"path":"sig/desk.rbs","line":14,"kind":"signature","text":"amount"}}
{"assumption":{"path":"","line":0,"reason":"every value typed ::_Paper is taken to be of ::Order or ::Refund, since the RBS gives no other class all its methods; any other object that untyped code passes in, as one of a class the RBS does not know, would still have the old name"}}
{"result":{"method":"::_Paper#total","to":"amount","family":["::Order#total","::Refund#total"],"edits":7,"elsewhere":1,"blockers":0,"assumptions":1,"verdict":"written","proof":"checked","input":"73be18cb9045a0c9ff4b11d59d07b9115f3870a0446f4d27aec1df92c06c3711","command":"tydy rename ::_Paper#total amount"}}
```

Read `family` before the write: it may hold classes you did not think of. Then ask whether another object can arrive there, such as one of a gem's class or a test double. An interface whose methods every object has, such as `to_s`, refuses. `--strict` refuses the assumption. `tydy refs '_Paper#total'` lists the same places.

## When a file outside the Steepfile spells the name

The checker did not read such a file, often a test, so a spelling there refuses unless its syntax settles it. `Shop::Item.total(rows)` follows the class the constant names. A call on self in a class that defines `total` itself is left; in a block it is an assumption, as is that def. A key such as `row.fetch("total")` is an assumption. Read these assumptions, and run the tests after the write. A call on a local or on the result of another call still refuses: rename those by hand, or add the file to the Steepfile.

## When a test double names the method

For Mocha cleanup, the rename follows a single literal in a direct
`C.any_instance.unstub(:name)` statement only when a later statement discards
its result. A saved proxy, a possible class alias, or a return value in use
blocks the rename. Mocha returns the list of removed method names.

A project definition of `any_instance` can return a proxy for a different class even if the checker reports Mocha. Check the proxy and the implementations of `stubs` and `expects` before changing any selector.

Mocha's `obj.stubs(:name)`, `obj.expects(:name)`, and `C.any_instance.stubs(:name)` are renamed when the checker says the call reaches Mocha's own declaration (`Mocha::ObjectMethods#stubs` or `#expects`, and `Mocha::ClassMethods#any_instance`) and the subject is of one class, or one class with interfaces that do not declare the name, whose method of that name is in the family. In the doubles fixture:

```sh
tydy rename 'Lamp#glow' shine
```

```jsonl
{"edit":{"path":"lib/lamp.rb","line":22,"kind":"test double","text":"shine"}}
{"edit":{"path":"lib/lamp.rb","line":23,"kind":"test double","text":"shine"}}
{"edit":{"path":"lib/lamp.rb","line":24,"kind":"test double","text":"shine"}}
{"edit":{"path":"lib/lamp.rb","line":25,"kind":"test double","text":"shine"}}
{"blocker":{"path":"lib/lamp.rb","line":30,"reason":"stubs(:glow) names the method by a literal","fix":"rename by hand, or call the method directly"}}
{"blocker":{"path":"lib/lamp.rb","line":31,"reason":"stubs(:glow) names the method by a literal","fix":"rename by hand, or call the method directly"}}
{"blocker":{"path":"lib/lamp.rb","line":32,"reason":"stubs(:glow) names the method by a literal","fix":"rename by hand, or call the method directly"}}
{"blocker":{"path":"lib/lamp.rb","line":33,"reason":"stubs(:glow) names the method by a literal","fix":"rename by hand, or call the method directly"}}
```

The blockers are a subject of `Lamp | Torch`, an untyped one, the hash form `stubs(glow: 3)`, and `Lamp & _Bright`, whose interface also declares `glow`. A `stubs` that the checker does not resolve to Mocha, as when the project reads no signature for Mocha, also blocks. RSpec's `receive(:name)` blocks too: its subject is an argument of `expect` or `allow`, and the calls JSON gives no argument types.

## When a template calls the method

The type checker does not read templates. Without more input, a spelling in a template's Ruby blocks; its text, CSS classes, comments and block locals do not. In the views fixture:

```sh
tydy rename 'Shelf#total' amount
```

```jsonl
{"blocker":{"path":"views/shelves/list.html.slim","line":3,"reason":"a template names total in its Ruby, and the type checker does not read templates","fix":"pass --templates with the compiled templates (docs/templates.md), or rename it in the template by hand"}}
```

When a tool can compile the templates into the folder `docs/templates.md` describes, pass it, and the command that writes it again after the write:

```sh
tydy rename 'Shelf#total' amount --templates /tmp/vp-compiled --write --compile 'ruby -I lib compile_views.rb . /tmp/vp-compiled'
```

```jsonl
{"edit":{"path":"views/shelves/list.html.slim","line":3,"kind":"template call","text":"amount"}}
{"result":{"method":"::Shelf#total","to":"amount","family":["::Shelf#total"],"edits":9,"elsewhere":0,"blockers":0,"assumptions":0,"verdict":"written","proof":"proven","input":"4dbe3fb1b1ed1c7be0ce8aea4ab5303cfe77c5851ef7708f8eb913e03717c050","command":"tydy rename ::Shelf#total amount"}}
```

If one line mixes calls to different methods or the compiler cannot account for each spelling, separate the expressions and recompile before retrying.

A compiler can supply a local for one render while another render omits it. Check each render before changing a bare name. In the views fixture, a partial with a blank line followed by `<%= summary %>` gives this blocker when renaming `Counter#summary` to `caption` with the compiled templates.

```jsonl
{"blocker":{"path":"views/shelves/_optional.html.erb","line":2,"reason":"tydy and the compiled template do not agree which spellings of summary on this line are locals","fix":"check whether every render supplies summary as a local. If omitted, the name may call a helper"}}
```

## When only a generator's note resolves the call

A generator of the project's RBS can give its own checker notes at the ends of lines, such as `# @type self: ::Host` on a module's `def`. tydy runs the checker on the plain file, so the call blocks. In the noted fixture:

```sh
tydy rename 'Host#label' title
```

```jsonl
{"blocker":{"path":"lib/labelled.rb","line":3,"reason":"the type checker could not resolve the call (no_method) on self","fix":"fix the type error first"}}
```

When the generator writes the noted texts into the templates folder (`noted` in `templates.json`, docs/templates.md), pass it, and the command that writes it again after the write:

```sh
tydy rename 'Host#label' title --templates /tmp/t80noted --write --compile 'ruby -I lib note_files.rb . /tmp/t80noted'
```

```jsonl
{"edit":{"path":"lib/labelled.rb","line":3,"kind":"call","text":"title"}}
{"result":{"method":"::Host#label","to":"title","family":["::Host#label"],"edits":3,"elsewhere":0,"blockers":0,"assumptions":0,"verdict":"written","proof":"proven","input":"1d417a8248bcf967a7b1558036fd25df936089549202d83fa96860b59ce9d46c","command":"tydy rename ::Host#label title"}}
```

A file that changed after its noted text was written refuses on line 1 when it spells the name: write the folder again.

## When sigfactory generates the signatures

- Before a rename, keep the generator's bundle and settings the same as for the baseline. Adding tools to that bundle can change which calls get types.
  If a Bundler 4 child switches to another Gemfile with its own default lockfile, clear the inherited `BUNDLE_LOCKFILE` in the child and set `BUNDLE_GEMFILE` to the absolute path.
  Check both lockfiles against their starting contents. Switching just the Gemfile can make the child rewrite the parent's lockfile.

- When a project checks committed signatures, run `bundle exec sigfactory checked --frozen DIR` before planning. Use the resulting Steepfile and pass the same folder to `--templates`.
  For a write, have `--compile` repeat the check on the edited sources and signatures, writing the same folder. Keep the frozen check on a retry.
  A refusal here can catch a stale forwarding annotation even when the Ruby calls and method declarations agree.

- If the generated interfaces differ, compare the parsed method sets and check for handwritten references before assuming a type changed its name.
  For example, changing `total` to `value` in `_Needs_receipt_and_total` can change the generated name and declaration order. A handwritten reference can keep the old name.
  Treat a unique match as a lead for review. A spelling alone cannot identify the interface. Regenerate in a separate copy and verify the whole diff.

## When a route still needs the method

These are three read-only plans for the same action. A route can be the only external caller even when `refs` lists only the definition and signature.

```sh
tydy refs 'Bazaar::Stall#open_stall'
```

```jsonl
{"reference":{"path":"lib/stall.rb","line":24,"kind":"def"}}
{"reference":{"path":"sig/stall.rbs","line":20,"kind":"signature"}}
{"assumption":{"path":"lib/stall.rb","line":29,"reason":"the string \"bazaar/stall#open_stall\" names open_stall as an action, which a router calls by name"}}
{"result":{"method":"::Bazaar::Stall#open_stall","family":["::Bazaar::Stall#open_stall"],"references":2,"elsewhere":0,"blockers":0,"assumptions":1,"complete":true}}
```

`complete` can be true **with assumptions**. Try `--strict` when working with dispatch by name. It makes the literal a blocker here.

```sh
tydy refs 'Bazaar::Stall#open_stall' --strict
```

```jsonl
{"blocker":{"path":"lib/stall.rb","line":29,"reason":"the string \"bazaar/stall#open_stall\" names open_stall as an action, which a router calls by name","fix":"--strict blocks a literal; leave out --strict to take it as data"}}
{"result":{"method":"::Bazaar::Stall#open_stall","family":["::Bazaar::Stall#open_stall"],"references":2,"elsewhere":0,"blockers":1,"assumptions":0,"complete":false}}
```

`delete` already blocks a literal naming the method, including a static `controller#action` string. Removing a live route changes behavior. Keep the action unless retiring or redirecting that route is part of the requested work.

```sh
tydy delete 'Bazaar::Stall#open_stall'
```

```jsonl
{"blocker":{"path":"lib/stall.rb","line":29,"reason":"the string \"bazaar/stall#open_stall\" names open_stall as an action, which a router calls by name","fix":"remove what names the method first"}}
{"assumption":{"path":"lib/stall.rb","line":29,"reason":"the string \"bazaar/stall#open_stall\" names open_stall as an action, which a router calls by name"}}
{"result":{"method":"::Bazaar::Stall#open_stall","edits":0,"blockers":1,"verdict":"refused"}}
```

### When a route reaches the action unspelled

`resources :posts` reaches `show` without spelling it, and an action that renders nothing itself renders the template of its own name. tydy does not read routes, so without more input a resources action of the named controller blocks. In the routes fixture:

```sh
tydy rename 'PostsController#show' reveal
```

```jsonl
{"edit":{"path":"lib/controllers.rb","line":9,"kind":"def","text":"reveal"}}
{"edit":{"path":"sig/controllers.rbs","line":6,"kind":"signature","text":"reveal"}}
{"blocker":{"path":"config/routes.rb","line":2,"reason":"the symbol :show in a file the type checker did not read","fix":"add the file to the Steepfile's check"}}
{"blocker":{"path":"config/routes.rb","line":8,"reason":"the symbol :show in a file the type checker did not read","fix":"add the file to the Steepfile's check"}}
{"blocker":{"path":"config/routes.rb","line":2,"reason":"a resources route may reach show without spelling it, and tydy does not read routes","fix":"pass --templates with the compiled routes (docs/templates.md), or keep the name"}}
{"result":{"method":"::PostsController#show","to":"reveal","family":["::PostsController#show"],"edits":2,"elsewhere":0,"blockers":3,"assumptions":0,"verdict":"refused"}}
```

With the compiled routes in the templates folder (docs/templates.md, "Routes"), the router's calls are places. A name that `resources` fixes still refuses; a route on another controller is left:

```jsonl
{"blocker":{"path":"config/routes.rb","line":2,"reason":"resources on line 2 reaches show by its conventional name","fix":"keep the name"}}
{"result":{"method":"::PostsController#show","to":"reveal","family":["::PostsController#show"],"edits":2,"elsewhere":1,"blockers":1,"assumptions":0,"verdict":"refused"}}
```

A route that spells the action is renamed with it, and keeps its path:

```sh
tydy rename 'PostsController#retry' redo --templates tmp/compiled --write --compile 'bin/compile-templates tmp/compiled'
```

```jsonl
{"edit":{"path":"config/routes.rb","line":4,"kind":"route","text":"retry, action: :redo"}}
{"edit":{"path":"lib/controllers.rb","line":17,"kind":"def","text":"redo"}}
{"edit":{"path":"sig/controllers.rbs","line":8,"kind":"signature","text":"redo"}}
{"result":{"method":"::PostsController#retry","to":"redo","family":["::PostsController#retry"],"edits":3,"elsewhere":0,"blockers":0,"assumptions":0,"verdict":"written","proof":"proven","input":"c66fcf92a1edbba178e705c2293a50e82e7277b310e302a1163ec1ad4a354d87","command":"tydy rename ::PostsController#retry redo"}}
```

## When an untyped receiver blocks a rename

For a Data member, use `--members` with both `refs` and `rename` only when the new member name is intended in constructors, `members`, `to_h` and `inspect`. Check consumers of serialized keys. In this plan, the uncertain receiver is in `Report#loose`, away from the requested definition.

```sh
tydy rename 'Line#label' name --members
```

```jsonl
{"blocker":{"path":"lib/shop.rb","line":56,"reason":"the receiver is untyped, so the call may reach ::Line#label","fix":"the parameter thing of ::Report#loose is untyped in its signature: give it a type"}}
{"result":{"method":"::Line#label","to":"name","family":["::Line#label"],"edits":7,"elsewhere":0,"blockers":1,"assumptions":0,"verdict":"refused"}}
```

Follow `thing` back to its callers. If they really pass `Line` and the result is a string, change `def loose: (untyped thing) -> untyped` to `def loose: (Line thing) -> String` in `sig/shop.rbs`. Recheck the contract. If several unrelated types are valid, keep that uncertainty visible and split the operation or narrow the receiver in the appropriate branch.

This run uses a shop copy with that specific signature correction. After a fresh plan, the eighth edit handles the newly resolved call.

```sh
tydy rename 'Line#label' name --members --write
```

```jsonl
{"result":{"method":"::Line#label","to":"name","family":["::Line#label"],"edits":8,"elsewhere":0,"blockers":0,"assumptions":0,"verdict":"written","proof":"checked","input":"53d0e47acb2fc14f68b2f7c1b5f6b800bdc35188aa649c4ef3dcd845aabc8610","command":"tydy rename ::Line#label name --members"}}
```

## block

When `&:size` blocks a rename, first make the send visible. Select the line containing the symbol proc. Every declaration reached by the iterator must yield one value. Check for an enclosing numbered parameter and use a parenthesized call.

```sh
tydy block lib/shop.rb:295 size --write
```

```jsonl
{"edit":{"path":"lib/shop.rb","line":295,"kind":"block","text":" { _1.size }"}}
{"result":{"block":"size","at":"lib/shop.rb:295","edits":1,"blockers":0,"verdict":"written","proof":"checked","command":"tydy block lib/shop.rb:295 size"}}
```

The example changes `names.map(&:size)` to `names.map { _1.size }`. Rerun `refs` and the original plan. An iterator yielding multiple values could pass the extras as arguments to the method. Keep the symbol proc if the change would discard them.

## private or delete

Keep an internal helper with `private` when all calls are implicit or use `self`. Verify that no route, external consumer or callback requires public visibility.

```sh
tydy private 'Tally#lines_of' --write
```

```jsonl
{"result":{"method":"::Tally#lines_of","edits":2,"blockers":0,"verdict":"written","proof":"checked","command":"tydy private Tally#lines_of"}}
```

Use `delete` when the method itself can disappear. Verify that each reference can go, including hooks the checker cannot see. Check that the diff removes the intended comment, definition and RBS declaration.

```sh
tydy delete 'Tally#spare' --write
```

```jsonl
{"result":{"method":"::Tally#spare","edits":2,"blockers":0,"verdict":"written","proof":"checked","command":"tydy delete Tally#spare"}}
```

## When a deletion is put back

In the `interface` fixture, `Box` includes `_Count` in RBS. It still owes an implementation even though no Ruby call mentions it. The independent check can catch this when the checker hides missing definitions.

```sh
tydy delete 'Box#count' --write --checker steep
```

```jsonl
{"difference":{"key":"[\"lib/box.rb\", \"Ruby::MethodDefinitionMissing\", \"Cannot find implementation of method `::Box#count`\"]","before":0,"after":1}}
{"difference":{"key":"missing implementation of ::Box#count required by RBS","before":0,"after":1}}
{"result":{"method":"::Box#count","edits":1,"blockers":0,"verdict":"not the same, put back","differences":2}}
```

In the `self_type` fixture, `Box` includes a module whose self type requires `count`. The Ruby files still type-check. The reason points to the broken RBS constraint. Keep the method or first redesign the contract with its consumers.

```sh
tydy delete 'Box#count' --write --checker steep
```

```jsonl
{"result":{"method":"::Box#count","edits":2,"blockers":0,"verdict":"not the same, put back","differences":1,"reason":"signature error after the write: sig/box.rbs:9: RBS::ModuleSelfTypeError: Module self type constraint in type `::Box` doesn't satisfy: `::Box <: ::_Counter`\n  ::Box <: ::_Counter\n    Method `count` is missing"}}
```
