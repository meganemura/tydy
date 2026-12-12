# Does a rename still reach the same class?

In the shop fixture, a gift overrides an item's price. Rename `Item#total` to
`price_total` and miss `Gift#total`. The cart still runs and now charges for
the gift. This development experiment checks which class supplies the method for each
call, even when the call still succeeds.

## Run

Use Lean 4 via the version in `lean-toolchain`, Ruby 3.3 or later and the gem's
existing development bundle. From the root of the repository run

```sh
(cd verification/rename && lake build && ruby protocol.rb && ruby generated.rb)
bundle exec ruby verification/rename/shop.rb
```

- `protocol.rb` checks inherited calls, accidental shadowing, stale names,
  missing methods and recovery from malformed input.
- `generated.rb` creates real Ruby classes whose methods return their owner's
  name. It compares the checker with CRuby for all 2,048 combinations of
  before and after method tables on two classes, two sent names on each
  side and two target families.
- `shop.rb` runs `tydy rename Item#total price_total --write --checker steep`
  on a temporary copy of the shop. It observes the sent names with TracePoint
  and reads the class paths and method tables from Ruby. The fixture fixes
  the intended family independently of the rename plan. The calls on
  `Item`, `Gift` and the unrelated `Box` all pass. Reverting just the override
  in memory makes only the gift fail, with `["owner"]`.

The gem ships none of this code. The experiment leaves the existing rename
checks and their verdicts unchanged.

## What Lean proves

In [Rename.lean](Rename.lean), `Reaches` defines which class supplies a
method. A call can continue to the parent only if the nearer class lacks
that name. `Spec` requires a common owner before and after, and the new
spelling exactly when the original call names the target and reaches its family.

- `lookup_iff` proves that the executable search agrees with those rules.
- `checkSpec_iff` proves that the executable verdict is true exactly when
  `Spec` holds for the supplied call and receiver.
- `exact_rename` proves a sufficient condition for any length of inheritance
  chain. If the original owner belongs to the target family, the destination
  name is fresh on the entire path, and each class applies exactly the family
  rename to its definitions, sending the new name reaches the original owner.

A check covers one receiver path of ordinary public instance methods under
single inheritance. The family, the unchanged class path, the captured names
and the method tables are inputs. Lean does not verify their extraction,
the JSON adapter, or the Ruby implementation. A passing case alone cannot
establish freshness, detect a change of body or an overwrite in the same class,
or cover other call sites. Mixins, dynamic dispatch through `method_missing`,
reflection, and the contents of signatures fall outside this model.

## JSON Lines

From this directory run `.lake/build/bin/rename-check`. Send one object per
line. The chain starts with the receiver class. Each frame lists only methods
defined there. This example misses the override.

```json
{"id":"gift","oldName":"total","newName":"price_total","family":["Item","Gift"],"sentBefore":"total","sentAfter":"price_total","chain":[{"owner":"Gift","before":["total"],"after":["total"]},{"owner":"Item","before":["total"],"after":["price_total"]}]}
```

```json
{"failed":["owner"],"id":"gift","ok":false}
```

`before_missing` means the original call did not resolve. Otherwise `name`
means the spelling is wrong, and `owner` means dispatch changed class or the
method disappeared. A success returns `ok: true` and an empty `failed` array.
Malformed requests return `error` and the string ID when available, or a
null ID. The checker then continues with the next line.
