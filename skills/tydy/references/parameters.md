# Change arguments and signatures

Decide whether to change one call, a method and all its callers, or the representation of several values. These examples are alternative changes on separate shop copies with Steep. Plan without `--write` first. The JSON Lines below are excerpts.

## param or keyword

Use `param` to change a parameter's name. A positional rename affects bindings inside the method. A keyword rename also changes the labels callers send. Check the new name for collisions with locals and implicit calls.

```sh
tydy param 'Tally#label_for' by carrier --write
```

```jsonl
{"edit":{"path":"lib/shop.rb","line":153,"kind":"def","text":"carrier"}}
{"edit":{"path":"lib/shop.rb","line":154,"kind":"local","text":"carrier"}}
{"edit":{"path":"lib/shop.rb","line":150,"kind":"call","text":"carrier"}}
{"edit":{"path":"sig/shop.rbs","line":76,"kind":"signature","text":"  def label_for: (::Integer count, carrier: ::String) -> ::String\n"}}
{"result":{"method":"::Tally#label_for","edits":4,"blockers":0,"verdict":"written","proof":"checked","command":"tydy param Tally#label_for by carrier"}}
```

Use `keyword` to change **how an existing positional value is passed**. Start with the last required positional parameter, with no optional or rest positionals. Convert from right to left if several values need names, checking each step.

```sh
tydy keyword 'Tally#weigh' unit --write
```

```jsonl
{"edit":{"path":"lib/shop.rb","line":145,"kind":"def","text":":"}}
{"edit":{"path":"lib/shop.rb","line":138,"kind":"call","text":"unit: "}}
{"edit":{"path":"sig/shop.rbs","line":74,"kind":"signature","text":"  def weigh: (::Integer amount, unit: ::String) -> ::String\n"}}
{"result":{"method":"::Tally#weigh","edits":3,"blockers":0,"verdict":"written","proof":"checked","command":"tydy keyword Tally#weigh unit"}}
```

## add or require-keyword

Use `add` to introduce a new keyword with a default. Existing callers can keep omitting it. Pass one Ruby expression as the default. Quote the entire expression so the shell preserves Ruby quotes. Use `--type` for a wider contract or when a literal cannot supply the type.

```sh
tydy add 'Tally#weigh' note '""' --type 'String?' --write
```

```jsonl
{"edit":{"path":"lib/shop.rb","line":145,"kind":"def","text":", note: \"\""}}
{"edit":{"path":"sig/shop.rbs","line":74,"kind":"signature","text":"  def weigh: (::Integer amount, ::String unit, ?note: String?) -> ::String\n"}}
{"result":{"method":"::Tally#weigh","edits":2,"blockers":0,"verdict":"written","proof":"checked","command":"tydy add Tally#weigh note \\\"\\\" --type String?"}}
```

Here `'""'` passes a Ruby empty string and `'String?'` also permits nil. Consider the cost and side effects of evaluating a default on every omission.

Use `require-keyword` when a keyword already exists and every caller should now make the decision explicitly. The default must be nil, a boolean, a simple symbol or a small integer. Existing explicit values stay in place.

```sh
tydy require-keyword 'Invoice#payable' tax --write
```

```jsonl
{"edit":{"path":"lib/pricing.rb","line":26,"kind":"def","text":"tax:"}}
{"edit":{"path":"lib/pricing.rb","line":31,"kind":"call","text":", tax: nil"}}
{"edit":{"path":"lib/pricing.rb","line":25,"kind":"signature","text":"  #: (Integer, tax: Integer?) -> Integer\n"}}
{"edit":{"path":"sig/pricing.rbs","line":12,"kind":"signature","text":"  def payable: (::Integer, tax: ::Integer?) -> ::Integer\n"}}
{"result":{"method":"::Invoice#payable","edits":4,"blockers":0,"verdict":"written","proof":"checked","command":"tydy require-keyword Invoice#payable tax"}}
```

In `?tax: Integer?` the leading question mark allows omission. The trailing question mark permits nil. The result `tax: Integer?` still accepts nil. If `**opts` may supply the key, establish the actual set of keys before changing the contract. Inspect forwarding and parameter reflection too.

## omit-default

Use `omit-default` when callers should follow future changes to a keyword's default. Keep the argument explicit if it pins a value or if an external subclass may override the method.

For this run, change `payable(100)` to `payable(100, tax: nil)` in `lib/pricing.rb` on a fresh shop copy. The Ruby default is nil and RBS permits omission.

```sh
tydy omit-default 'Invoice#payable' tax --write
```

```jsonl
{"edit":{"path":"lib/pricing.rb","line":31,"kind":"call","text":""}}
{"assumption":{"path":"lib/pricing.rb","line":26,"reason":"no external subclass overrides ::Invoice#payable and edited calls should follow future changes to the default of tax"}}
{"result":{"method":"::Invoice#payable","edits":1,"blockers":0,"verdict":"written","proof":"checked","command":"tydy omit-default Invoice#payable tax"}}
```

The first call becomes `payable(100)`. The second keeps `tax: 20`. The definition and signature stay intact. Only nil, booleans, simple symbols and small integers qualify. Check for overrides, overloads, repeated keys and forwarding. Spell out splats and move comments away from the argument before retrying.

## split-flag

Use this read-only suggestion when callers pass both literal values to a required positional `bool`. Count from 1 and give the name for `true` first. In the `flags` fixture, the second parameter of `Price#quote` selects express or standard pricing.

```sh
tydy split-flag 'Price#quote' 2 express standard --checker steep
```

```jsonl
{"excluded":{"path":"lib/price.rb","line":7,"column":49,"reason":"flag is not a true or false literal"}}
{"excluded":{"path":"lib/price.rb","line":17,"column":5,"reason":"reaches ::Label#quote"}}
{"excluded":{"path":"lib/price.rb","line":23,"column":5,"reason":"no unique typed declaration"}}
{"candidate":{"path":"lib/price.rb","line":7,"column":6,"from":"quote(amount, true)","to":"express(amount)"}}
{"candidate":{"path":"lib/price.rb","line":7,"column":27,"from":"quote(amount, false)","to":"standard(amount)"}}
{"result":{"method":"::Price#quote","position":2,"candidates":2,"excluded":3,"counts":{"express":1,"standard":1},"ruby":["def express(amount) = self.quote(amount, true)","def standard(amount) = self.quote(amount, false)"],"rbs":["def express: (::Integer) -> ::Integer","def standard: (::Integer) -> ::Integer"],"impact":"Keep ::Price#quote. Review the new public methods, reflection and the extra stack frame."}}
```

Steep checks the proposed methods, signatures and callers together in memory. Each wrapper must reach the original method and preserve its result type. Keep the original method for runtime choices. Review each `excluded` call and check how the new public methods affect reflection and dispatch. A subclass or a reopened class can intercept a wrapper and stop the suggestion.

## drop or inline-param

Use `drop` when the body does not read a required positional parameter. A discarded argument could still have side effects. Inspect every caller and preserve needed evaluation before trying again.

```sh
tydy drop 'Tally#lines_of' verbose --write
```

```jsonl
{"result":{"method":"::Tally#lines_of","edits":3,"blockers":0,"verdict":"written","proof":"checked","command":"tydy drop Tally#lines_of verbose"}}
```

Use `inline-param` when the body still needs the value but every caller supplies the same simple literal. The old binding becomes a local at the top of the method. Keep the parameter if callers disagree, defaults depend on it, or the method is an external API with unknown callers.

```sh
tydy inline-param 'Pricing#charge' currency --write
```

```jsonl
{"edit":{"path":"lib/pricing.rb","line":9,"kind":"call","text":""}}
{"edit":{"path":"lib/pricing.rb","line":9,"kind":"call","text":""}}
{"edit":{"path":"lib/pricing.rb","line":4,"kind":"def","text":"amount"}}
{"edit":{"path":"lib/pricing.rb","line":5,"kind":"local","text":"    currency = :jpy\n"}}
{"edit":{"path":"lib/pricing.rb","line":3,"kind":"signature","text":"  #: (Integer) -> [ Integer, Symbol ]\n"}}
{"edit":{"path":"lib/pricing.rb","line":2,"kind":"signature","text":""}}
{"edit":{"path":"sig/pricing.rbs","line":2,"kind":"signature","text":"  def charge: (::Integer) -> [ ::Integer, ::Symbol ]\n"}}
{"result":{"method":"::Pricing#charge","edits":7,"blockers":0,"verdict":"written","proof":"checked","command":"tydy inline-param Pricing#charge currency"}}
```

The two `Pricing#charge` calls both passed `:jpy`. An unrelated `Fee#charge` call passing `:usd` stays as it was. A narrower receiver type in the body can cause rollback even if the Ruby value looks identical.

## reorder or group

For `reorder`, list **every** required positional parameter exactly once, in the desired order. Keep the order of side effects intact. If the arguments are calls, consider naming their results in their original order first.

```sh
tydy reorder 'Tally#weigh' unit,amount --write
```

```jsonl
{"result":{"method":"::Tally#weigh","edits":5,"blockers":0,"verdict":"written","proof":"checked","command":"tydy reorder Tally#weigh unit,amount"}}
```

Use `group` for adjacent required positionals representing one concept. Supply the selected names in their current order, then a fresh class name. `--as` chooses the new local parameter name. It defaults to the snake case of the class name.

```sh
tydy group 'Tally#weigh' amount,unit Weight --as weight --write
```

```jsonl
{"result":{"method":"::Tally#weigh","edits":7,"blockers":0,"verdict":"written","proof":"checked","command":"tydy group Tally#weigh amount,unit Weight --as weight"}}
```

The example defines `Tally::Weight` with `Data.define(:amount, :unit)`. Calls now pass `Tally::Weight.new(amount: @cart.sum, unit: "kg")`. Check the reader names and both forms of the generated constructor. Use `reorder` first only if safe.

## preserve-object

Choose this when a private helper receives several attributes of an object that already exists. In the `whole` fixture, both callers compute the area of a parcel. The following read-only query checks the proposed change with Steep in memory. Omit `--write` and `--calls`.

```sh
tydy preserve-object 'Shipping#area' --checker steep
```

```jsonl
{"candidate":{"parameters":["w","h"],"object":"parcel","type":"::Parcel","readers":["::Parcel#width","::Parcel#height"],"entry":["w = parcel.width","h = parcel.height"],"rbs":"private def area: (::Parcel parcel) -> ::Integer"}}
{"site":{"path":"lib/shipping.rb","line":12,"object":"parcel"}}
{"site":{"path":"lib/shipping.rb","line":16,"object":"box"}}
{"result":{"method":"::Shipping#area","blockers":0,"verdict":"suggested","calls":2,"warning":"The helper now depends on the whole object. Review side effects and exceptions as the reads move into the helper."}}
```

The proposal changes `area(box.width, box.height)` to `area(box)`. Read each attribute once at the beginning of the helper, in the order listed under `entry`. This shortens the argument list and makes the helper depend on `Parcel`. Keep the separate parameters if the helper should work with values from unrelated sources.

Use a regular private instance method with required positional parameters and one signature. Every caller must read the same public methods on a local of the same concrete type. Look at each blocker's location for mixed callers, untyped dispatch, splats, blocks, overrides and intervening evaluations. A later argument such as `bump(box)` could mutate the object before the proposed reads. Keep those reads at the call site. Review exception handling, reflection, side effects and any inline type annotations before adopting the suggestion by hand.

## data-keywords

When only one positional Data construction is hard to read, leave the constructor and other callers alone. Select a single call on a constant. The plain `Data.define` order must agree with the RBS `.members` tuple and both `.new` signatures.

```sh
tydy data-keywords lib/quote.rb:28 --write
```

```jsonl
{"edit":{"path":"lib/quote.rb","line":28,"kind":"keyword","text":"width: "}}
{"edit":{"path":"lib/quote.rb","line":28,"kind":"keyword","text":"height: "}}
{"result":{"at":"lib/quote.rb:28","edits":2,"blockers":0,"verdict":"written","proof":"checked","command":"tydy data-keywords lib/quote.rb:28"}}
```

`Size.new(w, h)` becomes `Size.new(width: w, height: h)`. Verify order even if the types are identical. Custom initialization, reopening the class, splats and ambiguous trailing hashes need separate review.
