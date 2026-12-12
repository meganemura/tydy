# Reshape a method body

Choose the scope of the new name. Use a local for one expression in the current method, a private method for a group of statements, or a constant for a literal shared by a class. Check for an existing helper before adding one.

These examples show selected JSON Lines from independent copies of the shop fixture with Steep. First plan without `--write`. Re-read line numbers after each change.

## extract-local

Select the exact source text of a single expression, once on that line. The name must be free in the scope. Here the rate is computed once before the calculation that uses it.

```sh
tydy extract-local lib/shop.rb:71 '100 + tax' rate --write
```

```jsonl
{"edit":{"path":"lib/shop.rb","line":71,"kind":"assignment","text":"    rate = 100 + tax\n"}}
{"edit":{"path":"lib/shop.rb","line":71,"kind":"read","text":"rate"}}
{"result":{"local":"rate","at":"lib/shop.rb:71","edits":2,"blockers":0,"verdict":"written","proof":"checked","command":"tydy extract-local lib/shop.rb:71 100\\ +\\ tax rate"}}
```

Check what ran before that expression. Moving a call ahead of an earlier side effect, outside a conditional or out of a loop can change the program. Select a smaller expression, or leave it where it runs. A condition used for type narrowing can also trigger a rollback.

## split-local

Select one of several direct assignments in a method. Give it a fresh local name. In this shop, `parts` first holds the items in a bundle. Later it holds the segments of a catalog path. Only the second use needs a new name.

```sh
tydy split-local lib/product_code.rb:7 segments --write
```

```jsonl
{"edit":{"path":"lib/product_code.rb","line":7,"kind":"assignment","text":"segments"}}
{"edit":{"path":"lib/product_code.rb","line":8,"kind":"read","text":"segments"}}
{"edit":{"path":"lib/product_code.rb","line":8,"kind":"read","text":"segments"}}
{"edit":{"path":"lib/product_code.rb","line":9,"kind":"read","text":"segments"}}
{"result":{"local":"parts","at":"lib/product_code.rb:7","edits":4,"blockers":0,"to":"segments","verdict":"written","proof":"checked","command":"tydy split-local lib/product_code.rb:7 segments"}}
```

An assignment takes effect after its right-hand side runs. Selecting `text = text.strip` with the name `clean` produces `clean = text.strip`. Steep compares the types of all reads, including that earlier value. Keep one variable when writes can meet along different control paths or a block captures the variable.

```sh
tydy split-local lib/product_code.rb:15 latest --write
```

```jsonl
{"blocker":{"path":"lib/product_code.rb","line":15,"reason":"a closure captures count across assignments","fix":"keep one binding or pass each value explicitly"}}
{"result":{"local":"count","at":"lib/product_code.rb:15","edits":0,"blockers":1,"to":"latest","verdict":"refused"}}
```

Here the lambda reads the second value of `count` when called. Splitting would change the result from `[2, 2]` to `[2, 1]`.

## inline-local

Select the **assignment** line. A value with observable work should be read once in the next statement, with nothing else evaluated first. This example moves `@cart.sum` to the start of the next calculation.

```sh
tydy inline-local lib/shop.rb:70 --write
```

```jsonl
{"edit":{"path":"lib/shop.rb","line":71,"kind":"read","text":"@cart.sum"}}
{"edit":{"path":"lib/shop.rb","line":70,"kind":"assignment","text":""}}
{"result":{"local":"subtotal","at":"lib/shop.rb:70","edits":2,"blockers":0,"verdict":"written","proof":"checked","command":"tydy inline-local lib/shop.rb:70"}}
```

Keep a local when it ensures that a query, iterator advance or mutation happens just once. Check object identity when a repeated expression allocates an object.

## extract

Choose an inclusive range of complete statements. Steep determines which locals enter the cut and which values must come back. Inspect `parameters`, `returns`, `signature` and the replacement call. Here `rounded` is read later so the caller assigns the result.

```sh
tydy extract lib/shop.rb:71-72 tax_rounded --write
```

```jsonl
{"edit":{"path":"lib/shop.rb","line":71,"kind":"call","text":"rounded = tax_rounded(subtotal, tax)"}}
{"edit":{"path":"lib/shop.rb","line":74,"kind":"def","text":"\n\n  private def tax_rounded(subtotal, tax)\n    taxed = subtotal * (100 + tax) / 100\n    taxed.round(-1)\n  end"}}
{"edit":{"path":"sig/shop.rbs","line":42,"kind":"signature","text":"\n  private def tax_rounded: (::Integer subtotal, ::Integer tax) -> ::Integer"}}
{"result":{"method":"::Till#tax_rounded","from":"lib/shop.rb:71-72","signature":"(::Integer subtotal, ::Integer tax) -> ::Integer","parameters":["subtotal","tax"],"returns":["rounded"],"blockers":0,"verdict":"written","proof":"checked","command":"tydy extract lib/shop.rb:71-72 tax_rounded"}}
```

A tail `return` can move with the method's last statements. For an earlier return, the surrounding code must ignore the selected statements' value and the cut must set no variable read later. With a non-nullable result, falling through can be signaled by nil. With a nullable result the new method returns a flag and the value. Keep each early return outside nested blocks and return at most one expression without a splat.

```sh
tydy extract lib/pricing.rb:47-48 special_price --write
```

```jsonl
{"edit":{"path":"lib/pricing.rb","line":47,"kind":"call","text":"special_price_value_returned, special_price_value = special_price(amount)\n    return special_price_value if special_price_value_returned"}}
{"edit":{"path":"lib/pricing.rb","line":50,"kind":"def","text":"\n\n  private def special_price(amount)\n    return [true, nil] if amount < 0\n    return [true, 0] if amount == 0\n    [false, nil]\n  end"}}
{"edit":{"path":"sig/pricing.rbs","line":22,"kind":"signature","text":"\n  private def special_price: (::Integer amount) -> [bool, Integer?]"}}
{"result":{"method":"::Discount#special_price","from":"lib/pricing.rb:47-48","signature":"(::Integer amount) -> [bool, Integer?]","parameters":["amount"],"returns":[],"blockers":0,"verdict":"written","proof":"checked","command":"tydy extract lib/pricing.rb:47-48 special_price"}}
```

Test a negative amount, zero and a positive amount. Both `[true, nil]` and `[true, 0]` must exit. Only `[false, nil]` continues. Keep guards in the caller if later calls depend on the narrowing they establish. Avoid extracting `yield`, `super`, a nonlocal loop exit, or a return from inside a block that may have its own return scope.

## use-method

Select a whole matching statement in another instance method of the same class and file, outside blocks. Name the existing private helper. It must take one required positional argument and have a one-line call expression as its body.

```sh
tydy use-method 'Quote#line_total' lib/quote.rb:5 --write
```

```jsonl
{"edit":{"path":"lib/quote.rb","line":5,"kind":"call","text":"line_total(row)"}}
{"result":{"method":"::Quote#line_total","edits":1,"blockers":0,"verdict":"written","proof":"checked","command":"tydy use-method Quote#line_total lib/quote.rb:5"}}
```

Here `row.price * row.qty` becomes `line_total(row)`. The reads must resolve to the same declarations as in the helper. Two occurrences of `rows.next` advance the iterator twice, so replacing them with one argument would change evaluation.

## inline-call

Select one call in another instance method of the same class. The wrapper and its destination must be public. Both calls must use implicit self, with no block. The wrapper forwards each required positional parameter once in order.

```sh
tydy inline-call 'ParcelSize#old_area' lib/parcel_size.rb:6 --write
```

```jsonl
{"edit":{"path":"lib/parcel_size.rb","line":6,"kind":"call","text":"area"}}
{"result":{"method":"::ParcelSize#old_area","edits":1,"blockers":0,"verdict":"written","proof":"checked","command":"tydy inline-call ParcelSize#old_area lib/parcel_size.rb:6"}}
```

Here `front` calls `area(w, h)` directly. The old method, its signature and the call in `side` stay available. The checker must resolve the new call to the wrapper's destination with the original result type. Keep the wrapper call if subclasses, runtime changes to method lookup or code that inspects the stack make that frame significant.

## inline

Use this when the abstraction can disappear everywhere. Start with a single expression, required positional parameters, simple arguments and no overrides. A body that reads its original `self` cannot simply run on a different object.

```sh
tydy inline 'Label#shout' --write
```

```jsonl
{"edit":{"path":"lib/shop.rb","line":83,"kind":"call","text":"@name.upcase"}}
{"edit":{"path":"lib/shop.rb","line":85,"kind":"def","text":""}}
{"edit":{"path":"sig/shop.rbs","line":49,"kind":"signature","text":""}}
{"result":{"method":"::Label#shout","calls":1,"blockers":0,"verdict":"written","proof":"checked","command":"tydy inline ::Label#shout"}}
```

Check the inserted expression at each caller. Keep the method if expanding it duplicates evaluation, changes constant lookup, or makes an important domain operation harder to see.
