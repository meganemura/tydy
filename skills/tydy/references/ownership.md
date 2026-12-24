# Choose the receiver and owner

Look at the body before choosing a command. If it depends on a parameter, try `move`. If it needs no object, consider `static`. If it needs its current receiver, consider a class hierarchy, an included module or a private reader.

Plan without `--write` first. Examples use fresh shop copies with Steep except for the controller refusal. JSON Lines show the result and selected details.

## delegate

For a chain such as `cart.lines.size`, give the first declaration, the second method name and a proposed public name. This read-only query uses Steep in memory. Omit `--write` and `--calls`.

```sh
tydy delegate 'Cart#lines' size --as line_count --checker steep
```

```jsonl
{"candidate":{"path":"lib/shop.rb","line":124,"column":23,"from":"cart.lines.size","to":"cart.line_count"}}
{"candidate":{"path":"lib/shop.rb","line":142,"column":5,"from":"cart.lines.size","to":"cart.line_count"}}
{"result":{"method":"::Cart#lines","second":"size","as":"line_count","candidates":2,"declarations":["::Cart#lines","::Array#size"],"ruby":"def line_count = self.lines.size","rbs":"def line_count: () -> ::Integer","impact":"Every ::Cart instance would answer line_count. Check respond_to?, framework dispatch and external callers."}}
```

Read each `candidate` and any `excluded` lines. Locations start at 1. The two calls in the new body must reach the original declarations with the same result types. The body calls the reader each time. Keep the original chain where arguments, blocks, safe navigation or unresolved types prevent a match.

Choose a non-generic project class without subclasses, two public methods without overrides and an unused name. Review external subclasses, Rails actions, dynamic attributes and reflection. Even a matching body changes `respond_to?`. Run the project's type checks and tests if you adopt a suggestion by hand.

## move

Choose a required positional parameter typed as one project class with a Ruby body and RBS declaration. In this example `width(@cart, 2)` becomes `@cart.width(2)`. The argument named `cart` becomes `self` and disappears from the parameter list. Use `--as NAME` to choose the destination method's name.

```sh
tydy move 'Shelf#width' cart --write
```

```jsonl
{"result":{"method":"::Shelf#width","to":"::Cart#width","calls":1,"blockers":0,"verdict":"written","proof":"checked","command":"tydy move ::Shelf#width cart"}}
```

A method can mention a parameter often and still depend on its original object. Here the body also reads `@cart`.

```sh
tydy move 'Shelf#caption' cart
```

```jsonl
{"blocker":{"path":"lib/shop.rb","line":128,"reason":"the body reads the Shelf it leaves (@cart)","fix":"pass what it needs as an argument, or move by hand"}}
{"result":{"method":"::Shelf#caption","to":"::Cart#caption","calls":0,"blockers":1,"verdict":"refused"}}
```

Look for a smaller operation that depends only on the parameter. [Extract it first](expressions.md), inspect its inferred inputs, then plan the move separately. Check that changing the receiver preserves evaluation order. Moving into a `Data.define` or `Struct.new` block is unsupported.

## instance

Choose a public class method used only within the application. Its first required parameter must have the same class as its owner. Keep an externally published class method. The check requires handwritten RBS and a single Ruby file containing the definition and all calls.

In the `instance` fixture, Steep confirms that the first argument of `Money.price_tag(money, unit)` is a local of type `Money`. The call becomes `money.price_tag(unit)`. The body now reads `self.amount` and calls to `Label.price_tag` stay unchanged.

```sh
tydy instance Money.price_tag money --write
```

```jsonl
{"edit":{"path":"sig/money.rbs","line":5,"kind":"signature","text":"  def price_tag: (::String unit) -> ::String\n"}}
{"edit":{"path":"lib/money.rb","line":11,"kind":"read","text":"self"}}
{"edit":{"path":"lib/money.rb","line":10,"kind":"def","text":"price_tag(unit)"}}
{"edit":{"path":"lib/money.rb","line":23,"kind":"call","text":"money.price_tag("}}
{"assumption":{"path":"lib/money.rb","line":10,"reason":"all callers of ::Money.price_tag are in this application"}}
{"result":{"method":"::Money.price_tag","edits":4,"blockers":0,"verdict":"written","proof":"checked","command":"tydy instance Money.price_tag money"}}
```

A subclass can change which method runs, and removing a constant lookup can skip an autoload. Both stop the move. An inherited private method also counts as a collision, including `Kernel#format`. Review any existing use of `self` and implicit calls before attempting the change.

## static

For a public instance method that uses only its arguments, check for an existing class method and overrides. Dropping an effectful receiver or `&.` could change behavior.

```sh
tydy static 'Tally#weigh' --write
```

```jsonl
{"result":{"method":"::Tally#weigh","to":"::Tally.weigh","blockers":0,"verdict":"written","proof":"checked","command":"tydy static Tally#weigh"}}
```

Here `weigh` becomes `Tally.weigh`. If the operation actually belongs to an argument, prefer `move` so the argument owns its behavior.

## pull-up and push-down

Pull up a public method when all subclasses should have it and the direct superclass already supplies what the body calls. Check constants resolved through nesting, subclass-only helpers and `super`. Review the assumption that siblings now respond to the name.

```sh
tydy pull-up 'Envelope#postage' --write
```

```jsonl
{"assumption":{"path":"","line":0,"reason":"every subclass of ::Parcel answers postage after the move, which a framework that looks methods up by name sees"}}
{"result":{"method":"::Envelope#postage","to":"::Parcel#postage","blockers":0,"verdict":"written","proof":"checked","command":"tydy pull-up Envelope#postage"}}
```

A Rails router can expose an inherited public method as an action. The `controllers` fixture uses `StoreController < ApplicationController`. The guard also covers `ActionController::Base`, `ActionController::API` and descendants, even without a known sibling.

```sh
tydy pull-up 'OrdersController#create'
```

```jsonl
{"blocker":{"path":"lib/orders.rb","line":8,"reason":"moving create to ::StoreController could expose it as a Rails action on other controllers","fix":"keep the action on ::OrdersController and share its implementation through a private helper"}}
{"result":{"method":"::OrdersController#create","to":"::StoreController#create","blockers":1,"verdict":"refused"}}
```

Leave the public action in its original controller. Making the action private would also break its original route. Consider sharing the underlying work through a private helper.

Push down when every typed receiver is one direct subclass or below it. Check the lost API on the parent and other subclasses. A caller typed as the parent is a reason to stop.

```sh
tydy push-down 'Parcel#seal' Envelope --write
```

```jsonl
{"assumption":{"path":"","line":0,"reason":"every subclass of ::Envelope answers seal after the move, which a framework that looks methods up by name sees"}}
{"result":{"method":"::Parcel#seal","to":"::Envelope#seal","blockers":0,"verdict":"written","proof":"checked","command":"tydy push-down Parcel#seal Envelope"}}
```

## rename-ivar

Keep the public method `Coupon#code` and rename the variable it reads. Choose a direct subclass of Object with a handwritten declaration, no subclasses and no mixins. Review the assumption about external reflection and persisted objects before writing.

```sh
tydy rename-ivar Coupon @code @token --write
```

```jsonl
{"edit":{"path":"lib/shop.rb","line":233,"kind":"write","text":"@token"}}
{"edit":{"path":"lib/shop.rb","line":237,"kind":"read","text":"@token"}}
{"edit":{"path":"sig/shop.rbs","line":113,"kind":"signature","text":"@token"}}
{"assumption":{"path":"","line":0,"reason":"no outside code reflects on @code or @token or relies on the stored layout of ::Coupon"}}
{"result":{"class":"Coupon","from":"@code","to":"@token","edits":3,"blockers":0,"verdict":"written","proof":"checked","command":"tydy rename-ivar Coupon @code @token"}}
```

The check reparses the class bodies and compares each read, write and declaration type. Accessors such as `attr_reader :code`, ambiguous block receivers, reflection, serialization and unchecked references can stop the change. Keep the old name if stored objects still need it.

## encapsulate

Choose a declared instance variable whose reads should pass through a private method. The reader name must be available in the hierarchy and unshadowed by locals. Writes stay in place. Check the inserted `def` and its private RBS declaration, especially with reopened classes.

```sh
tydy encapsulate Till @cart --write
```

```jsonl
{"edit":{"path":"lib/shop.rb","line":70,"kind":"read","text":"cart"}}
{"edit":{"path":"lib/shop.rb","line":75,"kind":"reader","text":"\n  private\n\n  def cart\n    @cart\n  end\n"}}
{"edit":{"path":"sig/shop.rbs","line":43,"kind":"signature","text":"  private def cart: () -> ::Cart\n"}}
{"result":{"reader":"cart","edits":3,"blockers":0,"verdict":"written","proof":"checked","command":"tydy encapsulate Till @cart"}}
```

## extract-module

Select related public methods defined together in one class body. Give a new module name and a comma list of **bare method names**. The class still owns the state and includes the module. Review each `create` record and how the file loads.

```sh
tydy extract-module Bazaar::Stall Charges gross,levy --write
```

```jsonl
{"create":{"path":"lib/charges.rb"}}
{"create":{"path":"sig/charges.rbs"}}
{"result":{"module":"Bazaar::Charges","methods":2,"edits":7,"blockers":0,"verdict":"written","proof":"checked","command":"tydy extract-module Bazaar::Stall Charges gross,levy"}}
```

The module's self type describes what its methods need from their host. In this case `price` is public. Direct instance variable reads, `super` and private dependencies can stop the extraction. A private reader from `encapsulate` alone cannot satisfy a public interface. Keep stateful work in the class or separate the logic that uses only the existing public contract.

## split

Use `split` when a class has grown too long and its members still belong to it. The new file opens the same class again, so constants, instance variables, private methods and `super` mean what they meant, and no signature changes. Members are `name`, `.name` for a class method, `Name` for a constant or a nested class, and `first..last` for a run in the order of the body.

```sh
tydy split Till::Receipt lib/till/receipt_tax.rb tax..print,tax_of,rate --write --checker steep
```

```jsonl
{"edit":{"path":"lib/till.rb","line":40,"kind":"member","text":""}}
{"edit":{"path":"lib/till.rb","line":62,"kind":"member","text":""}}
{"edit":{"path":"lib/till.rb","line":82,"kind":"require","text":"\nrequire_relative \"till/receipt_tax\"\n"}}
{"create":{"path":"lib/till/receipt_tax.rb"}}
{"result":{"class":"Till::Receipt","file":"lib/till/receipt_tax.rb","members":5,"edits":3,"blockers":0,"assumptions":0,"verdict":"written","proof":"checked","command":"tydy split Till::Receipt lib/till/receipt_tax.rb tax..print,tax_of,rate"}}
```

The new file is read after the class body ends, so a member that runs while the class loads stays:

```sh
tydy split Till::Receipt lib/till/receipt_tax.rb initialize --checker steep
```

```jsonl
{"blocker":{"path":"lib/till.rb","line":25,"reason":"Till::Receipt.empty, which runs while the class loads, calls initialize","fix":"keep it here, or move what calls it"}}
{"result":{"class":"Till::Receipt","file":"lib/till/receipt_tax.rb","members":1,"edits":0,"blockers":1,"assumptions":0,"verdict":"refused"}}
```

A nested class moves whole when it is a member of the class around it: `tydy split Till lib/till/receipt.rb Receipt`. Name the file with `--in FILE` where several files open the class. Where rbs-inline writes the signatures, run it again after the split.

## move-file

Use `move-file` to put files into another folder of a project that requires them by hand. The classes keep their names. Under an autoloader, use `class --move-file` instead.

```sh
tydy move-file lib/till/coin.rb lib/till/cash --write --checker steep
```

```jsonl
{"edit":{"path":"lib/till.rb","line":3,"kind":"path","text":"till/cash/coin"}}
{"move":{"from":"lib/till/coin.rb","to":"lib/till/cash/coin.rb"}}
{"result":{"folder":"lib/till/cash","edits":1,"moves":1,"blockers":0,"assumptions":0,"verdict":"written","proof":"checked","command":"tydy move-file lib/till/coin.rb lib/till/cash"}}
```

Signatures that rbs-inline generated move with their source. Read each assumption: it names a path that may be the file's and stays as it is, such as a URL. A computed `require_relative` near a moved file refuses.
