# Verification experiments

In the shop fixture, a gift overrides an item's price. Rename `Item#total` to
`price_total` and miss `Gift#total`. The cart still runs and now charges for
the gift. This development experiment checks which class supplies the method for each
call, even when the call still succeeds.

## Run

Run `sh verification/check.sh` from the repository root for the complete
suite. See the [verification index](../README.md) for prerequisites and
commands for each area. The early rename runs use these checks.

- `Audit.lean` checks the named theorems and walks declarations in the
  model, CLI and certificate modules. Only Lean's standard `propext`,
  `Classical.choice` and `Quot.sound` axioms are permitted. Review the
  statements and extraction assumptions separately.
- `protocol.rb` checks inherited calls, accidental shadowing, stale names,
  missing methods and recovery from malformed input. In both modes it also
  tests reordered, missing and duplicate entries and an occupied destination.
- `generated.rb` creates real Ruby classes whose methods return their owner's
  name. It compares the checker with CRuby for all 2,048 combinations of
  before and after method tables on two classes, two sent names on each
  side and two target families.
- `shop.rb` runs `tydy rename Item#total price_total --write --checker steep`
  on a temporary copy of the shop. It observes the sent names with TracePoint
  and reads the class paths and method tables from Ruby. The fixture fixes
  the intended family independently of the rename plan. The calls on
  `Item`, `Gift` and the unrelated `Box` all pass. Reverting just the override
  in memory makes only the gift fail the dispatch check, with `["owner"]`.
  Adding an unrelated `Gift#discount` keeps every call working. Only the
  stronger `--edits` check catches this second mutation.
- `hierarchies.rb` generates Ruby and RBS for `Item`, `Gift < Item` and
  `BoxedGift < Gift`. Each descendant either inherits or overrides `total`.
  The script runs the real rename through Steep on all four combinations
  and repeats them with `price_total` already defined in one of the three
  classes. The four fresh renames must preserve all twelve observed calls
  and update both Ruby and RBS. The twelve collisions must be refused,
  leaving every file byte for byte unchanged.
- `coverage.rb` runs a real rename and checks two literal cart calls with
  two concrete receivers each. It also loads a Ruby-only subclass, removes
  paths, swaps in duplicates and corrupts the evidence for a single site.
  It checks integer returns on the same rewrite and on a changed price.
- `forward.rb` checks a second fixture that forwards one integer. It
  reconstructs a Lean proof from the rename and challenges it with three
  mutations that must fail.
- `effects.rb` checks the order in which two arguments append symbols to
  a log. It checks both successful calls and exceptions that prevent
  method entry.
- `argument_order.rb` checks edits that move, remove or repeat computed
  constant parents. The observable effects include exception prefixes.
- `split_local.rb` compares reads before and after a local split. The
  `--guard` variant checks both paths of an early return and a predicate
  that raises.
- `catalog.rb` splits the second assignment in the shop's
  `ProductCode#describe` and checks the order of its calls, including
  a conditional `pop`.

The generated cart takes an `Item`. Its one call can reach different methods
when the cart receives a `Gift` or a `BoxedGift`. In particular, a subclass
can inherit `total` and already define `price_total`. Renaming the parent's
method then redirects the call on the subclass, even though the declared
receiver type stays the same. The script compares the actual owner and result
in CRuby with the Lean verdict for each concrete receiver.

The gem ships none of this verification code. See the [Lean adoption plan](../PLAN.md)
and the [experimental results](history.md) for the decisions behind these cases.

## What Lean proves

In [Rename.lean](../lean/Rename.lean), `Reaches` defines which class supplies a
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
- `preserves_body` covers every previously resolved call on such a path,
  including a same-named call outside the family. Assuming the caller uses
  the expected spelling, lookup still reaches the original owner. Exactly
  one original declaration maps to that slot. Its abstract `BodyId` is the
  pair of the original owner and original method name.
- `checkEdits_iff` proves that the opt-in check accepts exactly when `Spec`
  holds, the destination is fresh on that path and the edited method tables
  are permutations of the expected tables. `checkEdits_preserves_body`
  uses those facts to prove that an accepted call preserves the owner and
  has a unique original declaration.

A check covers one receiver path of ordinary public instance methods under
single inheritance. The family, the unchanged class path, the captured names
and the method tables are inputs. Lean does not verify their extraction,
the JSON adapter, or the Ruby implementation. The default check tests
dispatch alone. The dispatch and edit checks do not compare Ruby method bodies or cover
unobserved call sites. Mixins, dynamic dispatch through `method_missing`,
reflection, and the contents of signatures fall outside this model.

For example, `Gift#total` could return Ruby's `__method__`. Its body would
still have the same original ID after a rename, yet its result would change.
The planner now refuses direct reads of `__method__` and `__callee__` in
renamed definitions. Indirect observations are still possible.
Even with `--edits`, an omitted class or method can hide a violation.
The guarantee applies only to the supplied path and tables after parsing.
Use unique JSON keys. A duplicate key can hide an earlier value.

## Availability without a send

A checker can omit `defined?(pair("tea"))` entirely. CRuby can return
`"method"` without executing `pair`. Renaming the definition alone leaves
a stale probe. A probe for a missing destination name can also change
from `nil` to `"method"`.

[defined_method.rb](../rename/defined_method.rb) compares an ordinary send with
a separate availability check. In both unsafe expansions the ordinary
call and exact table edits still pass `checkEdits`. TracePoint confirms
that the probe does not call the method. The shared planner refuses
both writes and permits two unrelated probes, one positive and one
negative. The source scan also protects deletion and method inlining.

[Rename.probes_preserved](../lean/Rename.lean) proves that an exact family
rename keeps availability unchanged for all probe names distinct from
the old and new spellings. The theorem covers arbitrary paths including
negative lookups. `checkEdits_preserves_probes` combines this result
with the edit checker. The model treats availability as public method
lookup on a fixed receiver path. It excludes custom reflection,
visibility changes and effects of evaluating a receiver or arguments.

The [certificate extractor](../support/certificate.rb) scans the two Ruby sources
independently of the planner and checks that the probe inventory is
unchanged. The generated shop proof includes the inventory guard.
The closed literal shop itself has no probes. Four planted probes
in the input or output must fail certificate generation even when the
ordinary evidence is unchanged. The JSON Lines protocol still checks
only the supplied evidence. Neither a list of observed sends nor an
edit certificate alone establishes that a Ruby source has no probes.

The planner errs on the side of refusal for a matching name inside
`defined?`, including nested calls and unrelated receivers with that
name. The type checker may not provide a receiver at those sites.

## Substituting the operand of defined?

Assigning `name = value` evaluates the call before `defined?(name)`.
In contrast, `defined?(value)` can inspect the method without invoking
it. Replacing a local with a string literal also changes the result from
`"local-variable"` to `"expression"`.

[Receiver.Defined.saved_iff](../lean/Receiver.lean) compares evaluation followed
by a local probe with a direct probe of the expression. It covers a
plain local, a string literal and a bare zero-argument method call.
For those three forms, return, exception and state agree exactly when
the operand is a local. The underlying operation's behavior, initial
state and method availability are arbitrary.

[defined_operand.rb](../locals/defined_operand.rb) extracts operands from the
actual or proposed expansions and replays the theorem. CRuby checks the
classification and call count. Both inline commands preserve a local
alias and refuse to substitute a literal. The local inline also refuses
to suppress a side effect or an exception. The reverse check applies
the same theorem to `extract-local` and rejects three unsafe extractions.

The `forced_call` theorem identifies the exception and final state
introduced by extracting the method operand. The `immediate_return`
theorem covers assigning an entire result and immediately returning
the new local. The four return controls move either a call or a whole
probe around that call. A raising method runs exactly once in the
first case and never in the second. This assumes a fresh binding with
no observer of the local environment.

The planners conservatively check nested operands too. The operand
theorem concerns direct operands only. A qualified receiver or a
compound operand may involve further evaluation.

## Constants inside defined?

`defined?(Ticket::LABEL)` can report `"constant"` or return nil.
A frozen string reports `"expression"` even when the same string is
the value of the constant. [Receiver.Defined.constant_ne](../lean/Receiver.lean)
proves the mismatch for the four classifications of literals supported
by the two commands. It leaves availability arbitrary. The more general
`observed_eq_iff` compares probes by availability and, for successful
lookups, the reported kind.

[defined_constant.rb](../constants/defined_constant.rb) checks four literal forms
in both directions, the three keyword literals on inline and a qualified
reference. It also tests name introduction. An absent `LABEL` in
`defined?(LABEL)` already blocks extracting a different expression
under that name. Two controls edit an ordinary value next to a probe.
These checks assume direct operands and fixed namespace bindings.
They do not model the effects of resolving a path or loading a file.

## Introducing a private reader

[Receiver.Defined.reader_iff](../lean/Receiver.lean) separates the effect of
rewriting a field probe from adding a private method. For a fresh reader
name, a direct probe in the model is preserved exactly when it observes
neither that field nor a send to that name. A local of the same spelling
is still a local. The `assigned_nil` theorem distinguishes the missing
field from a field set to nil even though ordinary reads return nil in
both cases.

[defined_reader.rb](../source/defined_reader.rb) compares `encapsulate` and
`extract` using the same probe lists. Extraction also introduces a
private method but leaves the observed field expression alone. The
`introduced_iff` theorem isolates this difference. The `probes_iff`
theorem covers ordered lists of arbitrary length under both edits.
Each replay checks that the proposed list actually matches the modeled
transformation. Ruby and RBS must match the expected edits on success
and stay untouched on refusal.

CRuby checks each probe before assignment, after assigning nil and
after assigning a string. Even the unsafe candidates preserve the
ordinary read. The proof assumes an
implicit receiver, a fixed method table apart from the new reader and
ordinary field access. The planner conservatively checks implicit calls
inside compound probes across project Ruby files, including unchecked
subclasses. This can reject a probe on an unrelated class. Templates,
dynamic code and reflective lookup are outside this check.

## Reflecting on a new private method

[Receiver.Reflection.preserved_iff](../lean/Receiver.lean) compares answers
before and after adding a fresh private method. It distinguishes the
class's own visibility table from inherited methods. For `respond_to?`,
a missing or false flag excludes private methods. For
`private_method_defined?`, false excludes ancestors. A query against
the class itself still sees the new definition. The theorem quantifies
over both truth values when a flag is an input.

[reflection.rb](../rename/reflection.rb) extracts the decoded name and flag
from direct calls in fixed fixtures. It checks both commands on CRuby,
including an escaped string, a symbol, an unrelated name and the two
values of a variable flag. These comparisons assume standard reflection
on the affected receiver or class, no dynamic method handling and a
fresh name throughout the hierarchy. The planner conservatively checks
matching literal names across receivers. Dynamic names and indirect
dispatch are outside this test.

## Observing reflective dispatch

[Receiver.Reflection.dispatch_iff](../lean/Receiver.lean) separates entering a
method, obtaining a bound or unbound method, and a lookup failure.
Adding a fresh private method changes a matching lookup. Public-only
operations still fail with the same exception class but report a
private method where the method was missing. A second equivalence
characterizes exactly when comparing only the exception class loses
that distinction.

[dispatch.rb](../rename/dispatch.rb) tests both private method introductions with
`send`, `__send__`, `public_send`, `method`, `public_method`,
`instance_method` and `public_instance_method`. It checks CRuby's
exception class, target and reason, invokes returned methods and checks
four unrelated lookups. The proof assumes ordinary method lookup
without overrides of reflection or dynamic handling of missing methods.
Method body execution and the exact text of CRuby's diagnostics are
outside this model.

## Following a local method name

[LocalDispatch.lean](../lean/LocalDispatch.lean) analyzes writes to a local
from the lookup backwards. A direct assignment stops the search.
A guarded assignment contributes a possible name and keeps earlier
values reachable. An uncovered path leaves the result unknown.
`origins_iff` proves exact coverage for independent branch choices.
`preserved_iff` connects the resulting decision to dispatch on every
path with a known target under the same fresh method assumptions.

A direct copy changes which variable to trace from that assignment
backwards. `project_eq` equates the backward trace with executing
assignments, conditional writes and copies in source order.
`copy_preserves` connects an accepted trace to dispatch. For example,
after `saved = key`, a later assignment to `key` cannot affect a lookup
through `saved`.

[local_dispatch.rb](../rename/local_dispatch.rb) runs both commands and reads
the locals through TracePoint just before the send. For each version
it compares 136 observations with the assignment history extracted by
Prism. Each fixture has at most one guard. Repeated correlated guards
in a real program can make the independent choice model conservative.

The planner handles consecutive assignments of symbols or frozen string
literals, direct copies in the same method and simple one-sided guards
on literal writes. It distinguishes
a possible match from a local it cannot resolve. The latter blocks direct
self lookups in affected instance methods, including known descendants.
The check does not establish the receiver of arbitrary calls, analyze
mutable strings or follow names through other expressions. Absence of
a blocker is not a proof for such code.

## Reflection in the repository and installed gems

From the repository root run
`bundle exec ruby verification/rename/reflection_survey.rb`. Add
`--sites` for the individual file, line, column, argument form, flag
and evidence behind each summary. The script parses the Ruby sources
in tydy's `lib` and `test` and each gem's `lib` tree without loading the
surveyed applications. It checks the installed gem versions and selected
source positions. The following counts use tydy at `57aed99`.

| Corpus | Files | No first argument, excluded | Calls with a first argument | Default `respond_to?` | Explicit `respond_to?` flag | Private lookup candidates | Candidates with literal names |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| tydy | 132 | 4 | 33 | 27 | 0 | 6 | 6 |
| RBS 4.3.0 | 111 | 0 | 53 | 3 | 0 | 50 | 31 |
| Steep 2.1.0 | 142 | 19 | 10 | 8 | 0 | 2 | 0 |
| Total | 385 | 23 | 96 | 38 | 0 | 58 | 37 |

The original survey matched the nine operation names then in
`Tydy::Source::PRIVATE_PROBES`. A zero-argument call like `plan.method`
has no name to inspect. Candidate counts further exclude
`respond_to?` when its second argument is missing, false or nil.
These are syntax counts. The receiver and the implementation of the
reflection operation may differ from the model. Steep's
`lib/steep/rake_task.rb:42` uses a custom `respond_to_missing?`.

Of the 58 candidates, 13 used unresolved locals, four used interpolation
and four used the result of another call. No local name in this sample
was resolved by the limited assignment model. The name in
`lib/rbs/cli.rb:961` can be assigned in callbacks. A different case at
`lib/rbs/cli.rb:151` combines a fixed prefix with a command selected by
a finite list. This offers a way to check real dispatch targets and
their signatures with explicit assumptions.

Adding deferred dispatch through `enum_for` and `to_enum` brings the
counts with a first argument to 134 for RBS (66 and 15 additional
sites respectively) and 67 for Steep (57 additional `enum_for` sites).
The replay checks the expanded counts and examples of both operations.
The table above records the earlier survey.

## Checking the RBS CLI's finite dispatch

At `lib/rbs/cli.rb:151` in RBS 4.3.0, a case arm for `*COMMANDS`
sends a method whose name is `run_` followed by the chosen command.
[cli_dispatch.rb](../source/cli_dispatch.rb) reads the pinned Ruby and RBS files,
checks their digests and uses Prism and RBS name resolution to pair
17 direct definitions with their declarations. It never invokes the
commands or writes into the gem.

From the repository root, generate and replay the evidence with

```sh
(cd verification/lean && lake build CliDispatch)
bundle exec ruby verification/source/cli_dispatch.rb --emit > /tmp/RbsCli.lean
(cd verification/lean && lake env lean -DwarningAsError=true /tmp/RbsCli.lean)
```

[CliDispatch.lean](../lean/CliDispatch.lean) checks the two positional arguments
independently. The `compatible_iff` theorem proves that slot inclusion
is equivalent to accepting all calls from the supplied argument domains.
`check_iff` requires a nonempty target list for each command and checks
every candidate. The generated `dispatch_accepts` theorem covers all 16
selected commands, any remaining list of strings and any instance of
`RBS::CLI::LibraryOptions`, provided the actual handler is represented.

Three mutations retain the name and arity checks but fail the contracts.
Adding `:prototype_file` selects a real helper expecting `String` and
`Array[String]`. Swapping arguments or overwriting `options` with a
string also fails. An absent target and a changed Ruby arity fail
earlier. A conflicting additional runtime candidate fails even though
the direct definition still passes. The declarations for `run_annotate`
and `run_subtract` accept `top` in the second slot, so checking just
those two would permit the string replacement.

The model assumes the listed commands stay fixed, argument parsing
leaves an array of strings, the usual `shift` and `to_sym` run and
`LibraryOptions.new` produces an instance of the resolved class.
The certificate covers direct definitions from the pinned source.
Overrides, reopens or a different runtime receiver can invalidate
coverage. Handler execution, array mutation after the call and actual
return values are outside the proof. A declared Integer result is
checked as part of the supported signature shape.

## Following the diff command

The two `run_diff` methods have different owners. The one on
`RBS::CLI` takes the remaining argument array and library options.
It calls `RBS::CLI::Diff#run` with two keywords. That driver checks the
format and sends `run_diff` or `run_markdown` to itself with one
`RBS::Diff` object.

[CliDiff.lean](../lean/CliDiff.lean) reuses the first dispatch proof.
`forwarded` proves that each keyword carries the value from its original
position and no label occurs twice. `keywords_accepted` checks the
Ruby parameter names and resolved RBS types. The keyword order differs
between the Ruby and RBS declarations. Reordering the two simple local
reads preserves their values. `resolved` checks a nonempty list of
public handlers with the expected owner, arity and input type for every
guarded format. Assigning `"diff"` after the guard is detected even
though both formats would still select an existing method.

[cli_diff.rb](../source/cli_diff.rb) parses the pinned driver and the RBS
declarations. The experiment accepts the original and reordered
keywords. It rejects seven edits covering missing, duplicated or
misbound keywords, the wrong receiver or constructed class, an extra
format and a replaced selector. From the repository root, run

```sh
(cd verification/lean && lake build CliDiff)
bundle exec ruby verification/source/cli_diff.rb --emit > /tmp/RbsDiff.lean
(cd verification/lean && lake env lean -DwarningAsError=true /tmp/RbsDiff.lean)
```

The argument identities are checked at keyword binding. The later
object is checked by its constructor class and handler contract.
Successful option parsing and construction, conventional lexical
constant lookup, no mutation of the selected format through aliases
and coverage of the actual runtime methods are assumptions. The
proof does not establish handler body behavior or output equivalence.

## Replay a real edit to the diff selector

[selector_roundtrip.rb](../source/selector_roundtrip.rb) copies the pinned RBS
4.3.0 driver and signatures into a temporary project. It runs tydy with
Steep to extract `"run_#{format}"` into `handler` at line 57, then inline
it again. Both writes report `proof: checked`. The original Ruby and RBS
bytes must be recovered. The separate Lean check covers each direction.

From the repository root, save the source pairs and proofs to a new directory.
Verify them against those exact bytes. To regenerate a proof, run
`issue` with the same four input paths.

```sh
(cd verification/lean && lake build CliPrefix)
d=$(mktemp -d)/driver
bundle exec ruby verification/source/selector_roundtrip.rb "$d"
bundle exec ruby verification/source/cli_selector.rb verify "$d/Before.rb" "$d/Before.rbs" "$d/After.rb" "$d/After.rbs" "$d/Extract.lean"
bundle exec ruby verification/source/cli_selector.rb verify "$d/After.rb" "$d/After.rbs" "$d/Before.rb" "$d/Before.rbs" "$d/Inline.lean"
bundle exec ruby verification/source/cli_selector.rb issue "$d/Before.rb" "$d/Before.rbs" "$d/After.rb" "$d/After.rbs" > "$d/Rebuilt.lean"
cmp "$d/Extract.lean" "$d/Rebuilt.lean"
```

[cli_selector.rb](../source/cli_selector.rb) recognizes this change and the constructor
argument below, each with one fresh ASCII local. One side must be the
pinned driver and both signatures
must match the pinned RBS file. All other bytes must stay intact. Prism
checks the binding and single read. The regenerated proof includes the
source digests. Verification compares the entire proof before passing
only the regenerated text to Lean. It never runs the supplied Ruby or
Lean. Exit status 0 reports success, 1 with `mismatch` reports stale or
altered proof bytes, and 2 with `unsupported` reports a file or shape
error. A Lean failure is a separate diagnostic. Running Lean alone on
a trusted proof file skips the source comparison.

[CliSelector.lean](../lean/CliSelector.lean) models construction of the selector
and the public send as stateful operations that can raise. For every
guarded format, the route has a candidate and both forms give the same
value or exception and final state. This includes a trace when the model
records one. It assumes pure local and self reads, unobservable local
writes, and the same selector construction and send semantics on both
sides. Observing the new local via `binding`, `eval` or `TracePoint` is
outside the claim. The route assumptions above still apply. The proof
does not execute the handlers or check whole-command output.

For contrast, the experiment renames the driver's `run_diff` to
`render_diff`. With `--strict`, tydy refuses without writing because
`public_send` names a method at runtime. In normal mode it writes with
`proof: proven` and that explicit assumption. Lean checks the resulting
Ruby and RBS inventory separately. The `diff` candidate is missing
while `markdown` still has one. The product verdict is unchanged.

## Replay moving an argument ahead of a constant lookup

The same run extracts `TypeName.parse(type_name).absolute!` at line 50
into `absolute_name` at line 49 and inlines it again. Both edits report
`proof: checked` and the original bytes are restored. With the directory
from the previous section, run

```sh
bundle exec ruby verification/source/cli_selector.rb verify "$d/Before.rb" "$d/Before.rbs" "$d/Constructor.rb" "$d/Constructor.rbs" "$d/ConstructorExtract.lean"
bundle exec ruby verification/source/cli_selector.rb verify "$d/Constructor.rb" "$d/Constructor.rbs" "$d/Before.rb" "$d/Before.rbs" "$d/ConstructorInline.lean"
```

Ruby originally looks up `RBS::Diff` before it computes the type name.
Extraction reverses that order. [CliConstructor.lean](../lean/CliConstructor.lean)
models both calls inside the argument, the fresh binding, the five
keyword values and the call to `new`. Assume looking up the receiver
always succeeds without effects. Then the two forms agree for **every
constructor** exactly when a successful type name computation leaves
the receiver value unchanged. Necessity follows by choosing a
constructor that returns the receiver itself. If the computation
raises, the same exception and state are observed in both forms.

Replay checks the pinned source and signature bytes, the exact edit
and the local binding as above. It rejects an old selector proof and
substituting `type_name` or `after_path` for the computed argument.
The `rbs_diff_constructor` response lists the two additional lookup
assumptions. They remain hypotheses of the proof. The local visibility
restrictions still apply. The equality ends at the constructor result.

Independent CRuby controls confirm a stable receiver and a raising
argument. Replacing a test constant during argument evaluation changes
which class receives `new`. With an autoload and a raising argument,
both versions raise, but only the original loads the file. These
controls use isolated classes. They do not assert that the installed
RBS gem changes the constant or autoloads it here.

## Where the two Diff constants come from

[cli_startup.rb](../source/cli_startup.rb) reads five pinned RBS 4.3.0 files.
Prism finds the two entry point requires, the payload require and
definition, the driver's autoload and class definition, and the
qualified constructor reference. It projects just those events into
[CliStartup.lean](../lean/CliStartup.lean). Other dependencies are assumed to
leave these slots alone.

A fresh CRuby child requires the installed `rbs` and `rbs/cli`, records
the two slots, loads the driver by reading `RBS::CLI::Diff`, and records
them again. It checks for a shadowing `RBS` in the lexical nesting and
compares the identity of the payload class across the two snapshots.
No client program or supplied source runs. From the repository root, run

```sh
(cd verification/lean && lake build CliStartup)
bundle exec ruby verification/source/cli_startup.rb --emit > /tmp/RbsStartup.lean
(cd verification/lean && lake env lean -DwarningAsError=true /tmp/RbsStartup.lean)
```

| Slot | After both requires | After reading the driver |
| --- | --- | --- |
| `RBS::Diff` | loaded at `lib/rbs/diff.rb:4` | same class |
| `RBS::CLI::Diff` | autoload registered at `lib/rbs/cli.rb:11` | loaded at `lib/rbs/cli/diff.rb:5` |

The generated proof checks agreement between the projected events
and both observed snapshots. A missing require, the wrong autoload
feature, an unqualified receiver, a wrong definition owner and a
shadowed namespace fail. A loaded slot returns its value without
changing state in the model. An unresolved slot delegates to a
possibly effectful operation.

The first read is justified **if the observed snapshot still applies**
at the start of the edit. Under the constructor proof's pure lookup
assumption, `remaining_condition` then reduces stability to whether the
same payload is found after a successful type name computation. It
does not show that the snapshot holds on other startups or that a
later computation leaves this constant alone. The source projection,
runtime probe and correspondence between a site and a class identity
remain trusted.

## An actual driver call that breaks stability

[selector_roundtrip.rb](../source/selector_roundtrip.rb) also runs the original
and extracted RBS drivers in six fresh CRuby processes. Each child
checks the exact SHA-256 for its internal fixture before loading it in
place of the driver autoload. The independent `issue` and `verify`
commands never load a supplied program. The test uses
`--format diff --type-name Foo` and stops on entry to the original
payload class's `initialize`, including an inherited call from a
subclass. It does not run the diff.

[The probe](../source/cli_prefix.rb) observes the string that reaches
`TypeName.parse`, the first implementation of `start_with?` it calls,
the payload identity after `absolute!`, and the actual class of the
constructed object. In every run option parsing supplied a different
String object from the argument and the parsed name was `::Foo`.

| Prefix check setup | First implementation | Original receiver | Extracted receiver |
| --- | --- | --- | --- |
| Ordinary input | String | original | original |
| Hook on the argument's singleton class | String | original | original |
| Hook prepended to String | SwitchPrefix | original | replacement |

The hook calls the usual prefix test after replacing `RBS::Diff` with
a subclass. The singleton hook does not follow the copied string.
The class-wide hook does. Only the extracted version looks up the
constructor after that replacement.

[CliPrefix.lean](../lean/CliPrefix.lean) compares observations relative to
each process's original payload. For a model matching the successful
computation and the observed class stability, with pure receiver
lookup, `criterion_iff` relates class agreement to the earlier
all-constructors criterion. The generated proof rejects a flipped
receiver in each pair and a pair taken from different setups. It
also shows why the prepended case cannot satisfy that criterion.

From the repository root, replay the generated observations in the saved directory

```sh
(cd verification/lean && lake env lean -DwarningAsError=true "$d/Prefix.lean")
```

This replays the recorded facts in a trusted proof file. The process
isolation, tracing and mapping from CRuby observations to the model
remain assumptions. The hook is introduced deliberately in the
experiment. The result says nothing about other inputs, other versions
of option parsing or the eventual output of the command.

## Check a recorded counterexample against the exact edit

Use [verify_prefix.rb](../source/verify_prefix.rb) to review the files saved by
`selector_roundtrip.rb` without running the driver. The example expects
exit status 3 for the counterexample.

```sh
status=0
bundle exec ruby verification/source/verify_prefix.rb "$d/Before.rb" "$d/Before.rbs" \
  "$d/Constructor.rb" "$d/Constructor.rbs" "$d/ConstructorExtract.lean" \
  "$d/Prefix.json" "$d/Prefix.lean" || status=$?
test "$status" -eq 3
```

There are two independent results on standard output.

| Scope | Expected status | Meaning |
| --- | --- | --- |
| `rbs_diff_constructor` | `verified` | The edit satisfies the conditional theorem. The response lists its two lookup assumptions. |
| `rbs_diff_observations` | `counterexample` | The recorded prepended hook violates receiver stability in that execution. |

The first check reads the Ruby and RBS files and regenerates the
constructor proof. The second checks the exact JSON encoding emitted
by the experiment. It binds the observations to both Ruby digests and
the digest of the regenerated proof, which includes the shared RBS
digest. Each setup has a pair of arrays in original then extracted
order. The fields record whether the string was copied, the first
owner, the parsed name, whether the class stayed the same, and
whether the original class received the constructor call.

The observation proof includes the regenerated theorem for this
exact change. Its `stability_refuted` theorem applies `Source.preserves`
to the observed counterexample. It rejects the stability hypothesis
for a model of that successful run, assuming pure lookup and faithful
identity observations. A conditional proof and a recorded violation
of one condition can therefore both be valid.

Only byte-matched regeneration goes to Lean. Exit 1 indicates
`mismatch` or `proof_failed`, and exit 2 indicates `unsupported`
including missing evidence. A failed first check stops before the
second. The reader recognizes only this experiment. The recording is
trusted evidence of the six runs. The digests check consistency. Reviewers must still establish
who recorded it. To repeat the experiment itself, generate a fresh
directory and compare `Prefix.json`.

## Moving a call across safe navigation

In `str&.include?(wrap((probe)))` a nil receiver skips both calls.
Extracting `probe` would evaluate it even on that path. Inlining
a preceding `chosen = probe` could instead suppress its exception.

[SafeNavigation.lean](../lean/SafeNavigation.lean) distinguishes the two
orders. One evaluates the receiver and then, only when non-nil,
computes the argument. The other computes the argument before the
receiver. `order_iff` proves that preserving every continuation is
equivalent to preserving a single observation that returns the two
values on the non-nil path. This observation also records whether
evaluation returned nil or raised, and the final state. For a pure
stable receiver read, `argument_iff` shows the exact condition on
the nil path. The moved computation must succeed and leave the state
unchanged. A continuation can include ordinary calls around the
argument. The receiver itself always runs once, as `receiver_once`
shows for an unobservable temporary.

The product checks the syntax path, including ordinary calls,
parentheses and argument nodes. It can conservatively refuse a call
even if an application knows it cannot raise or have effects.
[safe_navigation.rb](../source/safe_navigation.rb) requires six refusals and
both edits of the receiver to succeed. It compares sixteen pairs of
CRuby results and effect traces for nil, non-nil, normal and raising
cases. The refused versions use the changes that the previous guard
allowed. These tests link the abstract evaluation orders to concrete
examples. The Lean proof does not cover the Prism traversal or
reflection on locals and source positions.

## Keeping a temporary inside a guard

In `probe&.upcase if allowed`, the receiver runs first **inside the
body**. Placing `chosen = probe` before the line would run it before
the predicate. The same issue arises with `unless` and with the
repeated bodies of `while` and `until`. The planner retains the outer
statement when a body's source range starts before the predicate.

[Modifier.lean](../lean/Modifier.lean) models an ordinary loop with a bound
on predicate checks. Exhaustion has its own outcome. Introducing
a temporary inside the body preserves every such run for an
unobservable local. A branch predicate can be saved once. An
exception from an expression in a skipped body distinguishes an
incorrect extraction. A separate counting example proves that for
any number of successful guard tests, moving the body computation
outside yields equal counts exactly when there is one iteration.

[modifier.rb](../source/modifier.rb) exercises all four modifiers. It compares
zero, one and three available guard successes, each with a normal
and a raising receiver. Even one iteration can expose the reversed
order. Four multiline bodies and two branch predicates round-trip.
The loop predicates and all four hoisted body computations are
refused without edits. The model leaves out nonlocal exits, post-test
`begin ... end while` and observations of local names or source lines.

## Extracting the RBS resolver's cache receiver

RBS 4.3.0 uses `inner = cache[context] ||= {}` at line 33 of
`lib/rbs/resolver/type_name_resolver.rb`. The receiver runs once,
before the key, the read and any conditional write.
[index_receiver.rb](../source/index_receiver.rb) extracts `cache` into
`saved_context_cache` using tydy and Steep in a temporary project.
Inlining restores the original bytes. It verifies the pinned Ruby
and signature digests, checks the complete expected edit and parses
the new bindings. From the repository root, run

```sh
(cd verification/lean && lake build IndexReceiver)
bundle exec ruby verification/source/index_receiver.rb --emit > /tmp/TydyIndexReceiver.lean
(cd verification/lean && lake env lean -DwarningAsError=true /tmp/TydyIndexReceiver.lean)
bundle exec ruby verification/source/index_survey.rb
```

[IndexReceiver.lean](../lean/IndexReceiver.lean) proves equality for the
two forms at a local key. `preserves` permits arbitrary effects and
exceptions in the receiver, bracket calls, default computation and
continuation. A successful write returns the assigned value even if
the writer returns something else. The continuation can observe
the updated local `inner` but must ignore the fresh temporary.
The model assumes identical method resolution, a fresh local, and
no observation of new bindings or source positions.

Independent CRuby probes run the actual `try_cache` body in isolated
modules. The controls instrument the cache, check identity of the
index and stored entry, and compare a hit, a miss and four exceptions
at receiver evaluation, read, write and yield. These comparisons
cover one real rewrite. The product's structural rule also handles
other keys. Only the receiver gains permission and only in a method's
direct statements. Product tests protect the key, skipped fallback,
safe navigation, earlier calls, modifiers, partial receivers and blocks.

[index_survey.rb](../source/index_survey.rb) counts indexed `||=` sites in
the three library trees and asks the planner to name each receiver
`saved_context_cache`. It performs no writes or type checks.
See the [review log](history.md) for measured counts.

## Where a new block assignment writes

Extracting `:after` from `entry&.fetch(:after)` into `chosen` can
overwrite a method's `chosen = :before`. A nil entry skips the read
but the new assignment still runs. A name declared only on a later
line outside the block has a different outcome. The block can then
introduce a fresh local.

After checking name availability, the planner parses the proposed
Ruby bytes with both edits applied. The inserted assignment and
replacement read must have the requested name at their expected
byte offsets and both have depth zero. A positive depth means the
binding belongs to an enclosing scope. An explicit block-local name
is already occupied, even at depth zero.

[BlockLocal.lean](../lean/BlockLocal.lean) treats the depth for a single
name as an index into a family of bindings. Given a fresh name,
zero depth at both tokens is necessary and sufficient to return the
assigned value whenever it is read and preserve every outer binding
for arbitrary input values. The proof allows a skipped read. It
assumes the parser supplies the correct depths and that new locals
are invisible to reflection. It does not justify moving arbitrary
computations across the guard.

[block_local.rb](../locals/block_local.rb) checks four refused captures,
including a lambda, two levels of nesting and a shadowing block
local. It also checks an occupied name and three permitted bindings.
The fourteen CRuby comparisons use both nil and a populated hash.
From the repository root, run

```sh
(cd verification/lean && lake build BlockLocal)
bundle exec ruby verification/locals/block_local.rb --emit > /tmp/BlockObservations.lean
(cd verification/lean && lake env lean -DwarningAsError=true /tmp/BlockObservations.lean)
```

## Preparing a symbol before a safe send

RBS 4.3.0 validates interfaces and aliases using a keyword value
`location: decl.decl.location&.aref(:type_params)`. Naming just
`:type_params` puts a symbol assignment before the earlier arguments.
A nil location skips the local read. It still reaches the outer
validator with a nil keyword value.

[EarlySymbol.lean](../lean/EarlySymbol.lean) combines the evaluation order
and binding proofs. A plain symbol always yields the same value
without effects or exceptions. The earlier calls and receiver
computation remain in place. They can update state or raise.
Both forms give the same value to the safe send, preserve outer
bindings and feed the same result and effects to the surrounding
call. The proof assumes no observation or reassignment of the
fresh temporary, and no observation of source positions.

The new planner allowance covers an ASCII identifier symbol such
as `:type_params` as the sole direct argument to a safe send. It
can occur within an ordinary argument or keyword value. The planner
checks both edited bindings. It retains the existing guards on
calls, interpolated symbols, assignments through an outer scope,
postfix conditions and loops.

[early_symbol.rb](../source/early_symbol.rb) pins the real Ruby and RBS files
and round-trips lines 238 and 299 with Steep. It checks the exact
edits and both depths. CRuby executes the two validation methods
in isolated modules with recording collaborators up to entry into
`validate_type_params`. Twelve paired scenarios check argument
identity and call order. They distinguish a nil receiver from an
`aref` returning nil and include exceptions from the earlier
argument, the receiver and the lookup. From the repository root, run

```sh
(cd verification/lean && lake build EarlySymbol)
bundle exec ruby verification/source/early_symbol.rb --emit > /tmp/TydySymbols.lean
(cd verification/lean && lake env lean -DwarningAsError=true /tmp/TydySymbols.lean)
bundle exec ruby verification/calls/symbol_survey.rb
```

[symbol_survey.rb](../calls/symbol_survey.rb) compares planner decisions with
the allowance enabled and disabled. It uses the name `component`.
It runs no type checks and writes no files.

## Where Steep reports a missing namespace

[diagnostic_range.rb](../source/diagnostic_range.rb) extracts `:name` from
`entry.decl.location&.aref(:name)` in Steep 2.1.0's signature
validator at line 674. It checks the original digest, exact edited
bytes and both local bindings. Inlining restores the original.
The copied project checks just this file with RBS, logger and Prism
libraries. The released gem omits Steep's own signatures. A
`written` result with `proof: checked` in this setup gives no
assurance that Steep itself is fully typed.

The experiment runs the pinned method, its edit and two fixed
mutations in isolated modules. A real RBS environment and Steep
checker validate `type Missing::price = Integer`. All four runs
produce one `RBS::UnknownTypeName` with the same message. With a
`# Café` comment and two spaces of indentation, the original and
edit highlight `Missing::price` at [14, 28). Using `:keyword`
highlights `type` at [9, 13). Using `:eq` highlights `=` at [29, 30).

[DiagnosticRange.lean](../lean/DiagnosticRange.lean) reconstructs this alias
form and calculates the token boundaries from its text. Positions
count Unicode scalar values from the beginning of the file. The
proof compares file, code, header and span, and shows exactly which
key locates the name. It reuses the earlier symbol proof for the
edit. Parsing, runtime observation and transcription remain trusted.
These observations cover two layouts of one alias and stop at
Steep's diagnostic object. From the repository root run

```sh
(cd verification/lean && lake build DiagnosticRange)
bundle exec ruby verification/source/diagnostic_range.rb --emit > /tmp/TydyLocations.lean
(cd verification/lean && lake env lean -DwarningAsError=true /tmp/TydyLocations.lean)
```

## Preserving the rest of a signature file

For an RBS file starting with a Japanese comment, removing a line
by passing a character index to a byte operation also removed the
preceding declaration. No Ruby code used that declaration, so both
`inline-constant` and `move-constant` reported a checked write.

[SignatureBytes.lean](../lean/SignatureBytes.lean) converts a character
position to the length of the UTF-8 prefix. The splice theorem
proves that replacing the resulting byte interval keeps the exact
bytes on either side. A second theorem composes deletion with an
earlier insertion in the original coordinates. It also covers pure
deletion when the inserted string is empty. These theorems assume
the intended boundaries are given. Determining which lines,
comments and annotations belong to a declaration requires a
separate check.

[signature_bytes.rb](../signatures/signature_bytes.rb) runs both commands with
ASCII, Japanese and supplementary characters before two constants.
It checks the parser's location for `NUM` and the complete observed
input and output, including the preceding `KEEP` declaration. It
also reconstructs the old line calculation and detects four
unintended deletions. Product tests cover two declarations sharing
a line and a move with a longer multibyte prefix.

```sh
(cd verification/lean && lake build SignatureBytes)
bundle exec ruby verification/signatures/signature_bytes.rb --emit > /tmp/TydySignature.lean
(cd verification/lean && lake env lean -DwarningAsError=true /tmp/TydySignature.lean)
```

## Preserving RBS annotation owners

Inserting a new method between `%a{ticket}` and `def value` changes
which method the annotation describes. This can happen without
changing a single byte of either the annotation or the existing
method. An insertion just after a trailing comment also gives the
new reader documentation that belonged to no method. The planner
checks for trailing comments only after the last member ends.
A line starting with `#` inside a multiline literal stays intact.

[ReaderMetadata.lean](../lean/ReaderMetadata.lean) observes each instance
method's name and ordered list of comment and annotation strings.
It requires a single fresh reader with no metadata and keeps the
original members in order after filtering it out. At any cut
where pending metadata would attach to the next method, an
insertion passes exactly when the pending list is empty. This
model assumes the parser's attachment rule at that cut. It makes
no claim about other declarations or annotation semantics.

[reader_metadata.rb](../source/reader_metadata.rb) checks the exact RBS
output of `encapsulate` for ASCII, Japanese and supplementary
prefixes. It parses both files with RBS. Two misplaced insertions
per file transfer either the annotations and documentation for
`value` or a trailing comment to the reader. Each mutation is
parsed again. The generated proof checks the observed attachments
against the model, including the order of annotations.

```sh
(cd verification/lean && lake build ReaderMetadata)
bundle exec ruby verification/source/reader_metadata.rb --emit > /tmp/TydyMetadata.lean
(cd verification/lean && lake env lean -DwarningAsError=true /tmp/TydyMetadata.lean)
```

## Which declaration keeps a constant's metadata?

[constant_metadata.rb](../constants/constant_metadata.rb) runs `inline-constant`
and `move-constant` on `Tea::NUM` with a Japanese comment containing
a supplementary character and two annotations. The last annotation
either shares the declaration line or sits just above it. The script
checks the full file and parses both versions with RBS. Moving the
constant also moves its metadata to `Jam::NUM`. Inlining removes it.
In both cases `Tea::KEEP` and `Tea#value` keep their original tags.

[ConstantMetadata.lean](../lean/ConstantMetadata.lean) checks one source
declaration and an optional fresh destination. Acceptance implies
that the old name disappears, the new name receives the same ordered
metadata exactly once on a move, and all other names retain their
entries in order. Four misplaced transfers to the following method
and two changes to annotation order fail this check. The association
of metadata with names is supplied by the parser. The proof does
not interpret annotation contents.

The same comparison checks a resolved constant type before and after
a move. RBS resolves the actual files, then the replay compares the
resulting types. The fixture declares `Jam::Exception` and moves
`::Integer | ::Exception | "::Tea"` to `Jam`. The replay rejects
both a name shortened to `Exception` and the altered literal
`"Tea"`. Name resolution is supplied by RBS. The planner prints
the resolved type and refuses any remaining relative type names.

Another replay runs rbs-inline before the move and again on the
edited Ruby. Both generated signatures and the edited RBS agree
on the resolved constant type. Leaving the original relative
`#:` annotation in place makes the regenerated signature
resolve to `Jam::Exception`, which the replay rejects. The
planner uses the original Ruby lexical scope to resolve a trailing
assertion. It requires explicit names for relative annotations in
files with rbs-inline imports, and refuses contextual types such as
`self`. The replay relies on the parser, resolver and generator.

The planner takes the comment and annotation ranges from the actual
declaration. Only whitespace may separate them. A comment inside
a gap can be unattached, so the planner leaves such cases alone.
The last line of a preceding multiline literal starting with `#`
also stays in place.

The [constant header replay](../constants/constant_header.rb) also extracts an
integer, a float, a symbol and a string under classes that define
their own `Integer`, `Float`, `Symbol` and `String`. It compares
the resolved type of each inserted declaration with the class of the
Ruby value. Each replay accepts the generated root type and rejects
the different type selected by removing the leading `::`.

```sh
(cd verification/lean && lake build ConstantMetadata)
bundle exec ruby verification/constants/constant_metadata.rb --emit > /tmp/TydyConstMetadata.lean
(cd verification/lean && lake env lean -DwarningAsError=true /tmp/TydyConstMetadata.lean)
```

## Deleting a class from a shared file

[delete_class.rb](../constants/delete_class.rb) removes `Gone` next to `Kept`.
The experiment compares the Ruby file to the expected remaining
class. Separately it checks the entire signature file and the RBS
parser's association of documentation and annotations with each
class. Three layouts use ASCII, Japanese and supplementary text.
A fourth case reopens the class around a blank line. The old editor
removed that shared separator twice and silently changed `## Keep`
to `# Keep`. Both versions parsed and type checked.

[DeleteClass.lean](../lean/DeleteClass.lean) checks that all openings of the
selected name are gone and that each other name keeps its entries
in order. For two cuts starting at the top of a file with a shared
separator, applying both original intervals consumes a prefix of
the surviving bytes. Taking their union keeps the suffix intact.
The proof assumes the supplied cuts. The planner is responsible
for finding the relevant declarations and their references.

The planner uses RBS locations from the project environment for
the declarations it removes. In these UTF-8 buffers a position
counts characters. The class reference scan separately parses
binary strings, whose positions already count bytes. Do not apply
the character conversion twice.

```sh
(cd verification/lean && lake build DeleteClass)
bundle exec ruby verification/constants/delete_class.rb --emit > /tmp/TydyDelete.lean
(cd verification/lean && lake env lean -DwarningAsError=true /tmp/TydyDelete.lean)
```

## Finding the end of an RBS header

In `class Tea %a{ticket}` the annotation belongs to the following
member. Inserting a constant directly after that line transfers the
annotation to the constant. Both signatures parse. A different
mistake arises with `class Tea < Array[` followed by the type
argument on the next line. Inserting after the name can break the
superclass type itself.

[constant_header.rb](../constants/constant_header.rb) runs `extract-constant`
and `move-constant`. It checks four successful files with multiline
type parameters, a superclass, a module self type or an ordinary
header comment. Two more cases put an annotation on the header
line. Both commands refuse and leave the files unchanged. The
experiment separately constructs the misplaced insertions and
reads the resulting metadata with RBS.

The generated examples apply [ReaderMetadata.lean](../lean/ReaderMetadata.lean)
for a fresh constant and [ConstantMetadata.lean](../lean/ConstantMetadata.lean)
for a move. Both check the ordered tags on existing members. The
experiment trusts the RBS parser for the header boundary and the
attachment of annotations. It checks complete files for these
layouts and makes no general claim about grammar coverage.

```sh
(cd verification/lean && lake build ConstantMetadata)
bundle exec ruby verification/constants/constant_header.rb --emit > /tmp/TydyHeader.lean
(cd verification/lean && lake env lean -DwarningAsError=true /tmp/TydyHeader.lean)
```

## When a wildcard hides another type

[import_sites.rb](../signatures/import_sites.rb) runs `delete-class Lib::Gone`
in eight projects with two methods returning nil. Under `use Lib::*`,
the written return type `Gone?` used to change from `::Lib::Gone?`
to `::Gone?` after a checked write. The same effect can occur in a
method type parameter bound. Putting `use Lib::Other as Gone` last
keeps the intended target. Putting it first lets the wildcard win.

The experiment checks the exact files after each command. For each
of six refusals it then removes the class in a temporary copy of
the RBS only. A fresh RBS environment and DefinitionBuilder at each
endpoint supply the two observed targets. RBS 4.3.0 can still
return a qualified name for a deleted type imported explicitly.
The experiment therefore reads declaration membership separately.
It also records every explicit import, including superseded ones.

[ImportSites.lean](../lean/ImportSites.lean) proves the check equivalent
to one target per represented site, the same bindings on both
sides, the same ordered explicit imports and a declaration for each
of those names at both endpoints. An accepted deletion rules out
a previous reference to the removed type among those sites and
imports. Dropping or duplicating a site fails. This trusts RBS
resolution, the extracted inventory and the chosen site keys.
It does not establish completeness of the Ruby scanner, other
consumers or files with name resolution disabled.

```sh
bundle exec ruby verification/signatures/import_sites.rb --emit > /tmp/TydySites.lean
(cd verification/lean && lake env lean -DwarningAsError=true /tmp/TydySites.lean)
```

## When the renamed class captures an unrelated alias

[rename_sites.rb](../rename/rename_sites.rb) runs `tydy class Lib::Gone New`.
With `use Lib::Other as New` followed by `use Lib::*`, a method
returning `New?` previously referred to `::Lib::Other?`. Renaming
only the class would redirect it to `::Lib::New?`. The planner
checks which import wins when the new name enters the wildcard.
It uses the byte extent of the original alias when writing the
absolute path. An explicit import of the old class blocks the edit.

The experiment checks all bytes in three files, resolves the two
method types again in a fresh environment and also tries renaming
only the declarations in a temporary RBS copy. Seven CLI writes
and one refusal are checked. Six of the eight declaration-only
controls fail the comparison. In the two that pass, a later alias
protects the binding without any change to the consumer.

[RenameSites.lean](../lean/RenameSites.lean) projects a name change over
the original inventory. An accepted result preserves each site
with its intended target and every resulting site comes from an
original one. For a previously absent destination, a site now names
the new class exactly when it previously named the old one. This
relies on the supplied inventory and RBS resolution. It makes no
claim about unrepresented type positions, dynamic Ruby dispatch,
or the meaning of the CLI's own `proven` field.

```sh
bundle exec ruby verification/rename/rename_sites.rb --emit > /tmp/TydyRenameSites.lean
(cd verification/lean && lake env lean -DwarningAsError=true /tmp/TydyRenameSites.lean)
```

## References in type parameters and module self types

[parameter_sites.rb](../signatures/parameter_sites.rb) uses ten small projects.
A nil method body can hide a missing class used only in a bound
such as `[X < Lib::Gone] () -> X?`. A short name under `Lib` may
even start resolving to a real class at the root. The same issue
arises under `use Lib::*` for a module constrained by
`_HasValue[Gone]`. A self type can also name a class nested
inside the module itself.

Each run checks the exact output of `class Lib::Gone New`. The
eight references to the class also block `delete-class` without
changing files. The experiment reads upper bounds, lower bounds,
defaults and self types back from RBS, checking the presence of
each named class or interface in the environment. Omitting a
necessary edit or capturing either of the two unrelated names
fails the comparison. Moving the same names into different roles
also fails in all ten cases.

[ParameterSites.lean](../lean/ParameterSites.lean) proves equivalence
between checking the transformed lists and comparing every index,
role and nesting depth under the intended rename. The extractor
handles named types with at most one argument per level. The
theorem assumes that RBS resolution and the extracted rows are
correct. It does not cover arbitrary RBS syntax or prove that a
given type satisfies its bounds.

```sh
bundle exec ruby verification/signatures/parameter_sites.rb --emit > /tmp/TydyParameterSites.lean
(cd verification/lean && lake env lean -DwarningAsError=true /tmp/TydyParameterSites.lean)
```

## Which class owns an alias?

In `class Lib::Gone::A = Object`, the path of the alias contains
`Lib::Gone` even though its target is `Object`. The two names
need independent checks. [declaration_owner.rb](../signatures/declaration_owner.rb)
reads the lexical owner and written name from the RBS source. It
then checks the combined path, existing owner and resolved target
in a fresh environment. An absolute name starts at the root even
when declared in another class.

[DeclarationOwner.lean](../lean/DeclarationOwner.lean) splits the path at
the boundary between enclosing declarations and the written name.
The proof shows that changing the component on the correct side
renames the full path and retains the suffix. It also checks the
target against its own intended rename.

Eight CLI writes cover qualified and nested class and module
aliases, an unrelated owner, a relative declaration under a
wildcard and an absolute path. Two attempts to remove an owner
left every file intact. Changing either the written name or the
resolved target alone failed all sixteen comparisons. The
experiment uses one alias per consumer, with a direct class or
module target. It trusts the parser and RBS resolution. It does
not check every reference in clients of that alias.

```sh
bundle exec ruby verification/signatures/declaration_owner.rb --emit > /tmp/TydyDeclarationOwner.lean
(cd verification/lean && lake env lean -DwarningAsError=true /tmp/TydyDeclarationOwner.lean)
```

## Editing inline annotations

[inline_comment.rb](../signatures/inline_comment.rb) renames `Old` in an
rbs-inline file. The fixture contains two Ruby methods that return
annotation-like text, a comment with a multibyte prefix and an RBS
union containing a string literal, a symbol literal and a class
name. CRuby returns the same string bytes after the rename. The
Ruby regression regenerates the RBS and checks the resolved types.

[InlineComment.lean](../lean/InlineComment.lean) checks that each candidate
edit lies wholly within an allowed range. Given comment ranges
that are disjoint from a protected literal, every accepted
comment edit is also disjoint from that literal. The replay checks
four edits against their annotation and name ranges, and rejects
candidate edits inside the Ruby and RBS strings or on a record key.
Prism supplies the Ruby spans. For parsed method annotations
and type assertions, RBS supplies the type-name locations. The
lexer supplies ranges for legacy forms. Adjacent annotation lines
retain their original byte positions when parsed together.

[rename_sites.rb](../rename/rename_sites.rb) also compares three rbs-inline
fixtures with wildcard and namespace imports. It resolves each
reference before the rename, immediately after the write, and
after regenerating RBS from the edited Ruby. Lean checks that the
regenerated references have their intended targets and match the
edited signatures. Restoring the old Ruby annotations changes the
wildcard target and leaves a dangling namespace-qualified type.
A direct import of the renamed class keeps its local spelling.
For an unaliased import, the move from `use Lib::Gone` to
`use ::Lib::New as Gone` preserves that spelling. The experiment
compares direct import keys and resolved sites, including a clause
that is shadowed by a later import. [RenameSites.lean](../lean/RenameSites.lean)
proves that retargeting while preserving the keys and order keeps
the same last clause for each spelling.

## When a new class name hides an existing alias

[alias_capture.rb](../signatures/alias_capture.rb) observes the declaration
selected for `New?` and its normalized target. The RBS 4.3.0
resolver reports the paths it tried. The experiment checks the
first existing declaration against `normalize_type_name?` and
the method type from DefinitionBuilder. It then runs
`tydy class Lib::Gone New` and repeats these observations.

Three of six projects need a qualification. The absolute spelling
`::New?`, a use outside `Lib` and a use in `class Lib::Kept` stay
unchanged. Only the nested form `module Lib` followed by
`class Kept` searches `Lib` as an enclosing lexical scope.
With `class New = Lib::Gone` even an unqualified reference can
still normalize to `::Lib::New` after the rename. Reverting only
the qualification shows that it now bypasses the alias.

[AliasCapture.lean](../lean/AliasCapture.lean) proves that inserting a
distinct binding captures the name exactly when every nearer
scope misses. Qualifying the original name makes the remaining
check depend on its normalized target. The proof assumes an
ordered lexical lookup and a supplied normalization function.
The six replays trust the RBS resolver, the extracted syntax and
the reported declaration inventory. Imports and direct collisions
are tested separately in Ruby.

```sh
bundle exec ruby verification/signatures/alias_capture.rb --emit > /tmp/TydyAliasCapture.lean
(cd verification/lean && lake env lean -DwarningAsError=true /tmp/TydyAliasCapture.lean)
```

## When a class name becomes a type variable

[type_variable.rb](../signatures/type_variable.rb) checks eight actual renames
of `Lib::Gone` to `Lib::New`. For the method signature
`[New] () -> Gone?`, spelling the result as `New?` would now
refer to the method's type parameter. Both versions accept a nil
body. Writing `::Lib::New?` keeps the reference to the class.

The experiment pairs each overload and tuple element with its
counterpart from DefinitionBuilder. All ten class references
keep the intended target. A separate occurrence already bound to
a parameter stays a variable. Forcing every reference to use the
bare spelling changes seven of the ten classes to variables.
The three unaffected sites include a singleton method where the
owner's parameter is out of scope.

[TypeVariable.lean](../lean/TypeVariable.lean) proves exactly when a
bare name denotes a class and verifies the qualification rule
against the observed bindings. It assumes the supplied parameter
lists, method kind and the class that lexical lookup would return
without a binder. The experiment uses optional returns, one tuple,
distinct binders and the two possible overload orders. The
binding rule alone makes no claim about arbitrary Ruby behavior
or the exhaustiveness of the RBS traversal.

```sh
bundle exec ruby verification/signatures/type_variable.rb --emit > /tmp/TydyTypeVariable.lean
(cd verification/lean && lake env lean -DwarningAsError=true /tmp/TydyTypeVariable.lean)
```

### Expanding aliases in bounds and defaults

[inline_bound.rb](../signatures/inline_bound.rb) runs four real `inline-type`
edits. A local `Lib::tea` denotes String while the root `tea`
denotes Integer. The experiment inspects each parameter of a
second alias, a handwritten method and an independent regeneration
of the method by rbs-inline. Restoring the old partial edit leaves
the handwritten method correct, but the other two sites silently
fall back to Integer.

[InlineBound.lean](../lean/InlineBound.lean) reuses the parameter index,
role and nesting depth from [ParameterSites](../lean/ParameterSites.lean).
If the replacement denotes the original alias and unrelated names
keep their meanings, checking the required expansion at every
site preserves the meaning of every observed name. The emitted
proof instantiates these premises for the two aliases and shows
that each partial edit changes a meaning. The model covers named
types nested in unary applications. Parsing, choosing sites,
name resolution and regeneration are trusted Ruby observations.
It does not prove arbitrary RBS type equivalence.

Run from the repository root after building the Lean project.

```sh
bundle exec ruby verification/signatures/inline_bound.rb --emit > /tmp/TydyInlineBound.lean
(cd verification/lean && lake env lean -DwarningAsError=true /tmp/TydyInlineBound.lean)
```

### Changing an initializer's type parameter

[constructor_bound.rb](../signatures/constructor_bound.rb) observes eight
`rename-type-param` proposals. The selected method keeps the
same binding in all eight. For the five refusals we replay the
proposed edits in a disposable copy and inspect the generated
constructor there. The other three checks read the actual files
written by tydy. The experiment uses the running RBS version's
`DefinitionBuilder` for both methods and constructors.

In RBS 4.3.0, a class and an initializer can both bind `A`.
The generated `.new` freshens the second binder and its argument
but leaves a direct bound `B < A` pointing to the first. A rename
can remove that collision or introduce one in a child class.
An existing collision in an unrelated method is harmless to
this comparison. The product compares whole overloads with
parameters numbered by position, both during preview and after
writing. For a method with bounds it checks the classes in the
loaded environment whose parameters include the old or new
name. That also covers an alias such as `alias initialize setup`.

[ConstructorBound.lean](../lean/ConstructorBound.lean) proves that two
references in the same bound accept exactly the same assignments
if and only if they select the same parameter. The compared slots
must differ from the constrained parameter. The model fixes the
direction and number of surrounding Array applications. It
distinguishes Integer, String, Object and invariant arrays of
these types. Both upper and lower bounds admit a distinguishing
assignment. The Ruby observation trusts RBS to build the overload
and extract the indices. The proof does not model inference,
diagnostics or error recovery in Steep.

Run from the repository root after building the Lean project.

```sh
bundle exec ruby verification/signatures/constructor_bound.rb --emit > /tmp/TydyConstructorBound.lean
(cd verification/lean && lake env lean -DwarningAsError=true /tmp/TydyConstructorBound.lean)
```

### Multiline annotations

[continuation.rb](../source/continuation.rb) expands an alias in a method
bound, an Array return type and a record containing a non-ASCII
literal. In all three cases an independent rbs-inline run selects
String after the edit. Restoring only the original Ruby file makes
the generated method select the root alias for Integer instead.

[Continuation.lean](../lean/Continuation.lean) uses the UTF-8 splice
theorem from [SignatureBytes](../lean/SignatureBytes.lean). Replacing any
number of continuation hashes with spaces preserves the byte
offset of the following name. The proof combines the byte length
of the file prefix with the character offset in the parsed type.
It checks the entire written file, including the CRLF example.

The extraction trusts Prism's selection of comments, rbs-inline's
grouping conventions and the RBS location for a single token.
Line breaks inside the name itself are unsupported. Tests vary
the continuation's column, indentation and blank lines. Run from
this directory after building the project.

```sh
bundle exec ruby verification/source/continuation.rb --emit > /tmp/TydyContinuation.lean
(cd verification/lean && lake env lean -DwarningAsError=true /tmp/TydyContinuation.lean)
```

### Expanding imported aliases

[inline_imports.rb](../signatures/inline_imports.rb) compares a handwritten
method, an independently regenerated method and another alias.
It exercises a wildcard, an imported namespace, both orders of
two overlapping imports and an absolute name. Restoring a stale
Ruby annotation redirects it to the root alias for Integer or
an earlier import for Symbol. The replay repeats all six cases
using the same imports in the handwritten signature. Ten writes
succeed and two deletions stop at a direct import, even though
another clause shadows it. Both the handwritten and regenerated
sites can agree on the same wrong name after a stale edit. The
check compares each site with its original binding too.

[InlineImports.lean](../lean/InlineImports.lean) combines the existing
checks for reference sites and alias expansion. With an equivalent
replacement and unchanged meanings for other names, every observed
site keeps its meaning. Sites initially bound to the same name
remain in agreement. Every observed explicit import still has a target.
The destination type can already exist. RBS and rbs-inline supply
the effective names in the snapshots. The proof assumes the site
list and the relevant declarations are complete.

The product uses inline imports in enabled Ruby files for leading
`@rbs` declarations and `#:` method types. Steep can give a trailing
assertion or a variable annotation a different interpretation.
The command still asks for qualification in those cases.

Run from the repository root after building the Lean project.

```sh
bundle exec ruby verification/signatures/inline_imports.rb --emit > /tmp/TydyInlineImports.lean
(cd verification/lean && lake env lean -DwarningAsError=true /tmp/TydyInlineImports.lean)
```

### Expanding a union in RBS itself

[inline_parser.rb](../signatures/inline_parser.rb) copies RBS 4.3.0's signatures
and `lib/rbs/inline_parser.rb` into a temporary project. It checks
the two source hashes, runs `inline-type RBS::InlineParser::Parser::module_context`
and compares the complete edited signature with the expected bytes.
The installed gem stays untouched. This experiment treats the copy as a
private project. The normal public gem guard still applies.

`RBS::DefinitionBuilder` supplies six positions across an Array
element, an optional result, a direct result and three parameters.
[AliasUnion.lean](../lean/AliasUnion.lean) proves that replacing the alias
with its union keeps acceptance at every supplied position, for
any fixed interpretation of its members. The Ruby extractor is
responsible for matching positions and resolving the imported
namespace. The proof covers the union at those positions, with
the same wrappers and other declarations assumed.

Steep reports 381 calls and the same nine pre-existing
`Ruby::MethodDefinitionMissing` diagnostics in this partial project
before and after expansion. Dropping `ModuleDecl` at just
`current_module!` fails the Lean check and adds a
`Ruby::MethodBodyTypeMismatch` diagnostic.

A second copy exercises `RBS::InlineParser::Diagnostic::t`.
Its declaration spans eight lines and has thirteen branches.
Both `Result#diagnostics` and `Parser#diagnostics` return an Array
of these values. Removing only the last branch from the first
reader leaves the observed Steep diagnostics unchanged. Parsing
`Choice = object() #: class-alias` produces an actual
`ClassModuleAliasDeclarationMissingTypeName` diagnostic.
The proof checks that this branch is present at the reader and
absent from the mutant. The parser inspects the text without
executing it.

[SignatureBytes.write_exact](../lean/SignatureBytes.lean) proves that
a list of nonoverlapping replacements made in reverse order
preserves the bytes between the edited spans. Both replays
supply the complete original and edited files. The reference
spans come from known declaration lines and unique spellings
in the pinned file. Changing the neighboring `type_fingerprint`
result fails the exact comparison even though the observed
union positions still agree.

The same replay extracts the union in
`visit_class_or_module_body`'s second required argument inside
`Parser < Prism::Visitor`. It checks the alias binding and both
real writes. The final signature has the original two branches
with qualified names and parentheses. The byte proof fixes the
header and argument offsets independently of Tydy's edits.

It also renames `module_context` to `parser_context` in the
signature containing the unrelated `use`. The declaration and
all six references change. Both names describe the same union at
each observed position. A stale spelling at `current_module!`
can resolve to a different root alias, so the proof rejects that
capture. The exact edit comparison keeps the import and
neighboring declarations intact.

The [direct import replay](../rename/rename_alias_imports.rb) checks explicit and
implicit local keys. It also preserves a direct import hidden by a later
wildcard. Dropping the new `as tea` changes an optional reference to the
root alias. Lean verifies the retargeted direct keys and compares the actual
RBS bindings at each of the four reference sites.

The [tuple replay](../signatures/annotation_tuple.rb) extracts the five-line return type of
`MethodTypeAnnotation.build`. It compares the nominal first position, the
union under the middle Array and the final union. The proof works for any
stable interpretation of the observed names, including Arrays of arbitrary
length. A parser run produces syntax errors in the last two positions. A
mutant that drops the error from the middle Array is rejected even though the
last position still admits it. Complete byte comparisons use bounded chunks
from the observed files and the same reverse-order splice theorem.

```sh
bundle exec ruby verification/signatures/inline_parser.rb --emit > /tmp/TydyParser.lean
(cd verification/lean && lake env lean -DwarningAsError=true /tmp/TydyParser.lean)
```

### Explicit Steep type arguments

[type_arguments.rb](../signatures/type_arguments.rb) checks three alias
expansions on a call that always returns nil. The
[observer](../signatures/type_applications.rb) uses a targeted TracePoint
on `Steep::AST::Node::TypeApplication#types`. It requires a
single distinct application location and argument vector in
each checked project. It observes what Steep 2.1.0 returned
independently of the refactoring's parser.

A stale `# $ tea, ::tea` resolves to two copies of the root
alias after deleting the nested one. The seemingly natural
`# $ (::String), ::tea` leaves only one argument. RBS excludes
the closing parenthesis from the first type's location and
Steep checks for the next comma at that location's end.
The command emits `# $ ::String, ::tea` and reparses the entire
list. Nested aliases still need parentheses for precedence.

[TypeArguments.lean](../lean/TypeArguments.lean) checks the length and
each position under any number of Array and optional wrappers.
The proof assumes stable meanings for other names and a
replacement equivalent to the removed alias. It verifies the
observed inputs to type application. Overload selection,
validation of bounds and inference after recovery are outside
this model. The Ruby tests also cover unions, record keys,
literals, Unicode and conservative refusal of unparsed suffixes.

Run from the repository root after building the Lean project.

```sh
bundle exec ruby verification/signatures/type_arguments.rb --emit > /tmp/TydyTypeArguments.lean
(cd verification/lean && lake env lean -DwarningAsError=true /tmp/TydyTypeArguments.lean)
```


### Extracting a local with explicit type arguments

[extract_type_arguments.rb](../signatures/extract_type_arguments.rb) runs the real
`extract-local` command on the first argument to an ordinary method
call. Steep resolves `# $ String` to `::String` before and after the
edit. In the old edit, the comment stayed next to a local read and
Steep observed no explicit type application. All three files return
`nil` under CRuby. Lean compares the observed lists for this fixture.

```sh
(cd verification/lean && lake build TypeArguments)
bundle exec ruby verification/signatures/extract_type_arguments.rb
```

## JSON Lines

From `verification/lean`, run `.lake/build/bin/rename-check`. Send one object per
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

To check the edit assumptions, run `.lake/build/bin/rename-check --edits`
with the same input. In this mode `fresh` means the destination name was
already present somewhere on the original chain. `table_edits` means some
class's definitions differ from the expected family rename. Order is
irrelevant, but duplicates count. The missed override above now reports
`["owner","table_edits"]`. A rejection can signal a violated precondition
even when this particular call still works.

## Checking coverage

Use `.lake/build/bin/rename-check --coverage` for a batch of calls that
should all change spelling. One request describes one intended rename.
The Ruby inventory and the RBS inventory must contain exactly the same
pairs of original call site and receiver, with matching ancestry. The
receiver is the first owner. The checker derives the evidence's owners
from the frames, so copying a different receiver's path cannot fill a gap.

```json
{"id":"cart","oldName":"total","newName":"price_total","family":["Item"],"inventory":[{"site":"Cart#bill","owners":["Gift","Item"]}],"rbs":[{"site":"Cart#bill","owners":["Gift","Item"]}],"paths":[{"site":"Cart#bill","sentBefore":"total","sentAfter":"price_total","chain":[{"owner":"Gift","before":[],"after":[]},{"owner":"Item","before":["total"],"after":["price_total"]}]}]}
```

- `inventory` reports empty evidence requirements or duplicate site and
  receiver pairs. `rbs_coverage` and `path_coverage` report insufficient or
  conflicting evidence, including an ancestry mismatch.
- `tables` reports conflicting definitions for the same class across paths.
  `spelling` reports a send outside the requested rename. `edits` reports
  that at least one path failed the edit validator.

[Coverage.lean](../lean/Coverage.lean) proves `checkCoverage_preserves_body`. For
each supplied inventory entry an accepted batch contains a matching RBS
entry and a checked path with the same site and owner sequence. That path
preserves the original declaration under the batch's rename.

In the closed fixture each Cart method has exactly one literal
`item.total` and takes an Item. Its method name identifies the site only
under this restriction. Prism enumerates original class declarations and
sends. The RBS parser reads the declared classes and Cart parameters.
Both extractors reject reopened classes and repeated method names before
building their parent maps.
Otherwise a second Cart declaration could silently erase the first one's sites.
TracePoint and Ruby reflection supply the paths independently. Adding
`BonusGift < Gift` only in Ruby produces six observations and four RBS
entries. Even perfect dispatch on all six paths cannot repair that gap.

The theorem assumes the supplied inventory, family and tables faithfully
describe the program. An omission shared by every input can escape this
check. The fixture is deliberately closed and does not discover arbitrary
Ruby call sites, dynamic class loading or future subclasses.

## Checking integer returns

Change the renamed item's price from 100 to 0. Every path and every
method name still passes `--coverage`. In CRuby, both cart calls now return
0 on an Item. The same calls on a Gift still return 0.

Run `.lake/build/bin/rename-check --returns` with the coverage request plus
two fields. For the one-path example above, add these fields to the object.

```json
{"beforeBodies":[{"owner":"Item","name":"total","value":100}],"afterBodies":[{"owner":"Item","name":"price_total","value":100}]}
```

Each listed method definition needs exactly one integer body, including
shadowed definitions. Extra, missing or duplicate slots fail `before_bodies`
or `after_bodies`. A missing or changed result fails `return`.

[Returns.lean](../lean/Returns.lean) defines a call's result by finding the first
defining class and reading the integer literal at its owner and method name.
`evaluate_iff` connects the executable lookup to the dispatch rules.
`checkReturns_preserves` proves that for every supplied inventory entry,
an accepted batch has a matching path where both calls return the same
integer. Missing both bodies cannot satisfy this condition.

[The fixture extractor](../support/literal_shop.rb) reads literals from both sources
with Prism. It accepts only the three fixture classes, the two ordinary
zero-argument price methods with one integer literal each and two cart
methods whose sole expression calls the price method on the item parameter.
It rejects extra statements, computed results, raises, effects, blocks,
safe navigation and argument passing. CRuby executes the fixture separately
to compare its four results. No observed return value enters the proof.

The extraction, the runtime environment and the correspondence between
the supplied tables and the actual Ruby sources remain assumptions.
This experiment makes no claim about general Ruby effects or exceptions.

All input modes reject repeated JSON object keys, including escape-equivalent
spellings. Duplicate request IDs within an object yield a null ID. The
reader checks before constructing the maps. This is a tested safeguard
outside the Lean theorems.

## Replay a concrete proof

[Shop.lean](../lean/Shop.lean) contains the four paths, signatures' receiver
inventory, method tables and integer bodies for an actual rename.
From `verification/lean`, replay with Lean alone.

```sh
lake build
lake env lean Shop.lean
echo 'import Shop
#print axioms Rename.Shop.preserves' | lake env lean --stdin
```

`Rename.Shop.accepted` uses kernel reduction to check this batch.
`Rename.Shop.preserves` applies the general return theorem to it.
Changing only the rewritten Item price to 0 makes the first proof fail.

To reconstruct the evidence from a fresh rename, run these commands
from the repository root with the development bundle installed.

```sh
bundle exec ruby verification/rename/coverage.rb --certificate > /tmp/Shop.lean
diff -u verification/lean/Shop.lean /tmp/Shop.lean
```

The normal `coverage.rb` run checks the same comparison. It requires the
exact intended RBS edit in the closed example and rereads the resulting
receiver inventory. A stale method name or changed parameter fails.
[The renderer](../support/certificate.rb) writes data and a fixed proof script.
The proof concerns those data. Checking that the data describe this
particular source tree still relies on Ruby, Prism, the RBS parser,
reflection and the fixture restrictions. No certificate is attached to
the public CLI verdict.

## Forwarding an integer

A cart calls `item.total(price)`. The item implements `total(amount)` by
returning `amount`. Renaming the method to `price_total` should leave both
the argument and the result equal to the original input. Testing with
100 misses a rewrite to `item.price_total(100)`. With 7 that edit returns
100 and the original returns 7.

[Forward.lean](../lean/Forward.lean) evaluates a local read in the caller's scope,
then binds the result to the callee's own formal. It also models integer
literals, so the constant mutation is a valid expression the checker can
reject. A read of another name has no value in this one-integer model.
`Forward.preserves` combines the coverage theorem with the binding checks.
[ForwardShop.lean](../lean/ForwardShop.lean) proves that for **every integer** the
actual argument and the result in both extracted programs equal the input.

From `verification/lean`, replay the forwarding proof and the original
zero-argument control with Lean alone.

```sh
lake build
lake env lean -DwarningAsError=true ForwardShop.lean
lake env lean -DwarningAsError=true Shop.lean
```

From the repository root, regenerate the forwarding evidence.

```sh
bundle exec ruby verification/calls/forward.rb --certificate > /tmp/ForwardShop.lean
diff -u verification/lean/ForwardShop.lean /tmp/ForwardShop.lean
```

The normal run of [forward.rb](../calls/forward.rb) compares the regenerated proof
and replays it. It requires Lean to reject a constant argument, a constant
callee body and an argument that reads the receiver instead of the integer.
CRuby runs independently on inputs 100 and 7.

The extractor accepts one known site and receiver. It checks the fixed
class and method layout with Prism, reads the actual parameter names and
expressions, and checks the parsed RBS signatures against both versions.
Only ordinary required positional parameters are supported. The fixture
requires matching RBS parameter names. Blocks, default arguments,
additional expressions and effects are outside the proof. The extracted
bindings and the Ruby-to-Lean translation remain trusted.

## Observing argument order

The cart now calls the following method. The body returns its first argument.

```ruby
item.total((log << :left; 7), (log << :right; 7))
```

Swapping the expressions still sends 7 and 7 and returns 7. Starting with
`[:start]`, CRuby instead records `[:start, :right, :left]`. The validator
also rejects skipping an append, using the first expression twice and
inserting a second append in the last expression.

The same rename also runs with an exception in the first argument.

```ruby
item.total((log << :left; raise ArgumentError), (log << :right; 7))
```

CRuby stops with `ArgumentError` and `[:start, :left]`. TracePoint records no
method entry. Moving the second append before the exception, moving the
exception to the second argument, changing its class or removing it fails
validation. Changing only the second argument to
`(log << :never; raise RuntimeError)` passes. The first exception makes
both the additional label and the second exception unobservable.

[Effects.lean](../lean/Effects.lean) evaluates each expression by appending labels
to a log and yielding an integer or raising. The second expression receives
the log left by the first on success. `first_raises` proves that a failed
first argument ends evaluation regardless of the second expression.
A separate static summary collects results and reachable labels from
syntax. `eval_eq` and `run_eq` connect the two computations.
[EffectShop.lean](../lean/EffectShop.lean) and [RaiseShop.lean](../lean/RaiseShop.lean)
prove that each real rename preserves method entry and argument values
if entered, return value or exception class, and the final log for every
initial log. Each `sample` fixes a concrete expected observation.

[The extractor](../calls/effects.rb) shares the direct site, signature and replay
checks with the forwarding experiment. Prism must see an ordinary two-argument
call, zero or more appends of literal symbols to the log parameter, and a
final integer or an explicit `raise ArgumentError` or `raise RuntimeError`.
Unsupported code such as `log.clear` fails extraction even when unreachable.
Only a direct read of the first parameter is allowed in the callee. The
model assumes an ordinary mutable Array, standard `<<` and `Kernel#raise`,
and standard exception constants. Messages, backtraces, rescue clauses
and arbitrary effects are outside the model.

From the repository root, reconstruct and replay both proofs.

```sh
bundle exec ruby verification/calls/effects.rb --certificate > /tmp/EffectShop.lean
diff -u verification/lean/EffectShop.lean /tmp/EffectShop.lean
bundle exec ruby verification/calls/effects.rb --raise-certificate > /tmp/RaiseShop.lean
diff -u verification/lean/RaiseShop.lean /tmp/RaiseShop.lean
(cd verification/lean && lake build && lake env lean -DwarningAsError=true Audit.lean)
```

## Splitting a local variable

The same Lake project hosts a second transformation. In
[split_local.rb](../locals/split_local.rb), the real command
`tydy split-local lib/product_code.rb:4 segments --write` splits the
middle assignment. The next assignment still reads its previous value
on the right-hand side.

```ruby
parts = text
segments = parts.strip
parts = segments.upcase
parts
```

[SplitLocal.lean](../lean/SplitLocal.lean) numbers preceding assignments in
reverse order. It checks that each read reaches the same slot in the two
programs, that calls keep the same names and that each operation occurs
in the same order. It only pushes the new binding after reading the
right-hand side. The semantics independently looks up values by name.

`SplitLocal.validated` proves that a successful check yields a common
outcome. A lookup failure on both sides cannot count as success. For
every input and initial state, the two runs return the same value or
exception and the same final state. The shared interpretation of a call
can include a heap or trace in the state. It takes only the method name,
optional literal argument, receiver and state. It cannot inspect the caller's local variables, source
locations or spelling of the assignment. Calls are assumed to terminate
with a value or exception.

[SplitShop.lean](../lean/SplitShop.lean) instantiates this result for the actual
edit. This first example uses a single straight-line method with one
parameter, local copies, ordinary calls to `strip` and `upcase` without
arguments, and a final local read. It checks that the RBS remains
unchanged. Restoring the stale `parts.upcase` read would yield
`" TEA "` instead of `"TEA"`. Both are strings. The proof fails for
that stale read, for returning the wrong local and for a changed call.

From the repository root, regenerate and compare the proof.

```sh
bundle exec ruby verification/locals/split_local.rb --certificate > /tmp/SplitShop.lean
diff -u verification/lean/SplitShop.lean /tmp/SplitShop.lean
(cd verification/lean && lake build && lake env lean -DwarningAsError=true SplitShop.lean)
```

## Splitting after an early return

The `--guard` example splits the assignment on line 5. The resulting
method body reads

```ruby
parts = text.strip
return text if parts.empty?
segments = parts.upcase
segments
```

For the input `" "`, this returns the original space. Testing `text.empty?`
instead would let execution continue, producing `""`. Changing just the early
return to `return parts` also produces `""`. The proof fails for both edits
and for a stale final read that would leave `" tea "` in lowercase after
stripping.

[GuardShop.lean](../lean/GuardShop.lean) checks the predicate's name, the binding
of its receiver and the reads in both branches. The shared predicate call
can change the state. `SplitLocal.branch_success` shows that the chosen
branch sees that updated state. `SplitLocal.branch_error` shows that a raised
exception keeps the state at that point and prevents both branches from
running. The proof allows any common, pure truthiness test on values.
Ruby treats only `false` and `nil` as falsey.

The CRuby test runs the real split on ordinary strings. It also overrides
methods on individual strings to log calls. Returning `nil` from `empty?`
runs `upcase` after the predicate. Returning `0` or raising `ArgumentError`
stops after the predicate. These probes exercise the operational model
independently of the RBS contract.

The Prism translation for this example accepts a return of one local
guarded by an ordinary `empty?` call on a local, without arguments or a
block. It rejects safe navigation, explicit alternatives and other
predicates.

```sh
bundle exec ruby verification/locals/split_local.rb --guard --certificate > /tmp/GuardShop.lean
diff -u verification/lean/GuardShop.lean /tmp/GuardShop.lean
(cd verification/lean && lake build && lake env lean -DwarningAsError=true GuardShop.lean)
```

## Checking the catalog method

[The catalog experiment](../locals/catalog.rb) copies the shop's
[ProductCode](../../test/fixtures/shop/lib/product_code.rb), RBS and
Steepfile into a temporary directory. It runs
`tydy split-local lib/product_code.rb:7 segments --write`. The result is

```ruby
parts = text.split(" & ")
return parts.join(" + ") if parts.size > 1

segments = text.delete_prefix("::").split("::")
segments.pop if segments.last == "Item"
segments.join("/")
```

[Catalog.lean](../lean/Catalog.lean) checks each expression as one local read
followed by an ordered list of calls. A call takes zero arguments, a
string literal or an integer literal. `SplitLocal.eval_pair` proves that
the second call consumes the first call's result and updated state.
`perform_success` shows that discarding the return value of `pop` keeps
the changed state for `join`. `eval_error` and `perform_error` show where
evaluation stops when a call raises.

The proof uses the same shared call and truthiness assumptions as the
simpler splits. A value can be a reference into a heap represented by
the state. The call interpretation handles any allocation of literal
arguments. The trusted reader accepts only the catalog's method names
and plain shop literals. It compares the RBS and the bytes surrounding
the method body, including `captured`, independently of the Lean proof.

CRuby exercises a bundle, a path ending in `Item` and a path that keeps
its last segment. A separate probe wraps methods on the individual
strings and arrays to observe calls. One case raises after the array
has changed and checks that `join` never runs. Swapping `last` and
`pop` still returns `"Shop/Tea"` for `"::Shop::Tea::Item"`. The changed
call order is observable and fails validation. Other checks cover stale
receivers, changed literals, missing effects and edits to `captured`.

```sh
bundle exec ruby verification/locals/catalog.rb --certificate > /tmp/Catalog.lean
diff -u verification/lean/Catalog.lean /tmp/Catalog.lean
(cd verification/lean && lake build && lake env lean -DwarningAsError=true Catalog.lean)
```

## Checking a split from files

[check_split.rb](../locals/check_split.rb) reads four ordinary files. Run it from
the repository root with the development bundle and a built Lean project.

```sh
(cd verification/lean && lake build)
bundle exec ruby verification/locals/check_split.rb 'ProductCode#describe' \
  before.rb before.rbs after.rb after.rbs
```

For a split of the shop's line 7, the output is

```json
{"status":"verified","target":"ProductCode#describe","from":"parts","to":"segments","line":7}
```

| Exit | Status | Meaning |
| --- | --- | --- |
| 0 | `verified` | Lean accepted the generated preservation theorem. |
| 1 | `failed` | The edit is outside the requested split or the binding check proved false. |
| 2 | `unsupported` | Evidence is missing or outside the accepted source fragment. |
| 3 | `error` | The verifier could not run or replay the proof. |

The last three cases report a reason. For a changed binding the verifier
proves `check = false` with Lean. A failure to build the positive proof
alone is insufficient. To save the positive proof, require a successful
exit before replaying the generated source.

```sh
bundle exec ruby verification/locals/check_split.rb --certificate 'ProductCode#describe' \
  before.rb before.rbs after.rb after.rbs > /tmp/SplitProof.lean &&
  (cd verification/lean && lake env lean -DwarningAsError=true /tmp/SplitProof.lean)
```

The verifier reads the Ruby and RBS files as data. It never loads them
or executes supplied Ruby or Lean. The proof contains the target and four
SHA256 digests in comments. Recompute these or regenerate the proof when
reviewing different files. Lean proves preservation for the extracted
programs. Parsing, checking the edit boundaries and translating those
programs remain trusted Ruby steps.

- Accept one top-level class without a superclass and distinct ordinary
  instance method definitions. Choose a method with one required local
  parameter and RBS type `(String) -> String`, optionally naming that
  parameter. The RBS file must have one matching class and only instance
  methods. It must stay byte-identical.
- Change one assignment of a repeatedly written local to a fresh local.
  Only that destination and its reads may change. The reader checks the
  entire source after undoing the renamed local tokens. This also rules
  out formatting edits and changes to unrelated methods. The proof checks
  only the selected method under the shared call assumptions above.
- Use assignments and a final local or call chain. A conditional may
  return one expression or guard one discarded send. The allowlist is
  `strip`, `upcase`, `empty?`, `size`, `last`, `pop`, `split`,
  `delete_prefix`, `join`, `==` and `>`, with the argument forms in
  [split_source.rb](../locals/split_source.rb). No blocks, safe navigation,
  reflection, magic comments or `__END__`. Comments containing `:` or
  `=` are conservatively rejected.
- Inputs are ASCII, up to 32 KiB per file, with names up to 48 characters,
  up to 20 statements in the target and four calls per chain. At most
  one guarded effect is supported because its two paths share a suffix
  that the generator emits twice.

[split_files.rb](../locals/split_files.rb) runs a real split, checks a separate
`Label#trim` example and replays both proofs. It tests long names, stale
reads, edits outside the target, missing signatures and inert Ruby code.
The trusted CRuby probes in other experiments only run on their fixtures.

## Measuring candidate coverage

Run `bundle exec ruby verification/locals/survey.rb` from the repository
root. This read-only scan counts Prism method definitions and those with
a simple assignment directly in the method's statement list. A repeated
local has at least two such writes. Assignments inside loops, blocks or
conditional branches do not contribute to this count.

For each method with a repeated local, the report shows the first file
or signature restriction encountered and the independent result of
translating the method body. It also includes methods with a single
assignment and a supported body, to find candidates for other edits.
A passing source check describes one side of a possible comparison.
It does not predict that Steep or the refactoring planner will approve
the edit. The catalog's real before and after files are checked separately.

## Inlining the sole immediate read

The shop's [PriceTag#print_label](../../test/fixtures/shop/lib/price_tag.rb)
uses a fresh local for one method call.

```ruby
text = label.strip #: String
text.upcase
```

[price_tag.rb](../locals/price_tag.rb) first checks that a direct inline is refused
without a write. It then runs `drop-assertion` and `inline-local` on the
copy. Both edits pass the planner's recheck. The resulting expression is
`label.strip.upcase`.

[InlineLocal.eval_append](../lean/InlineLocal.lean) proves that evaluating a
concatenated list of calls threads the same result and state through both
lists. An exception in the first list stops the second list. The checker
requires a fresh local, a chain starting at the parameter and exactly one
immediate use as the next receiver. [PriceTag.lean](../lean/PriceTag.lean) proves
that all three extracted programs have a single common outcome. It uses
the existing split check for the preparation step and the new rule for
inlining. The proof makes no claim about Steep's inference after dropping
a type assertion. It assumes the shared call semantics above, including
the restriction on observing caller locals.

An ordinary input `" tea "` gives `"TEA"` even with reversed calls.
The validator rejects that change. The CRuby test separately instruments
the receiver of each send, checks the order and values, and raises after
logging the first or second call. The trace must stop at that call in
each version. These probes use only the trusted shop source.

For other files with the same method shape, run the read-only
[inline verifier](../locals/check_inline.rb). The two-stage form accepts an
unannotated method. The three-stage form checks the removal of exactly
` #: String` following the first assignment. Other source restrictions
and exit statuses are the same as for the split verifier. The RBS and
surrounding source must stay unchanged. Each stage is read as data.

```sh
bundle exec ruby verification/locals/check_inline.rb 'PriceTag#print_label' \
  prepared.rb prepared.rbs after.rb after.rbs
bundle exec ruby verification/locals/check_inline.rb --certificate 'PriceTag#print_label' \
  before.rb before.rbs prepared.rb prepared.rbs after.rb after.rbs > /tmp/InlineProof.lean &&
  (cd verification/lean && lake env lean -DwarningAsError=true /tmp/InlineProof.lean)
```

Regenerate the shop proof from the actual edits with

```sh
bundle exec ruby verification/locals/price_tag.rb --certificate > /tmp/PriceTag.lean
diff -u verification/lean/PriceTag.lean /tmp/PriceTag.lean
```

## Inlining a receiver with nested arguments

The survey's `first_receiver` count finds two-statement methods where
the first statement assigns a local and the second starts a receiver
chain at that local. One example is `Tydy::CLI#line_of`.

```ruby
text = File.binread(File.join(options[:root], edit.path))
text.byteslice(0, edit.from).to_s.count("\n") + 1
```

[Receiver.lean](../lean/Receiver.lean) models a tree of local reads, constants,
literals and calls. A call evaluates its receiver, then its arguments
left to right, then sends the message. The first exception keeps the
state at that point and prevents all subsequent work. The model permits
stateful interpretation of constants and literals as well as sends.

[LineOf.lean](../lean/LineOf.lean) checks that the assignment uses only the
declared parameters, that the temporary is fresh and that the assigned
expression replaces precisely the receiver evaluated first. All other
arguments must be unchanged and independent of the temporary. A second
read of that local inside an argument fails even if the argument text
is unchanged. `Receiver.validated` proves equal outcomes for any shared
interpretation and input environment. The same assumptions about
termination and observation of local variables apply here.

[line_of.rb](../locals/line_of.rb) runs the library's inline planner on a copy,
checks the enclosing source and the generated signature, and reconstructs
the proof. It tests seven observed operations, injecting an exception
at each in turn. It executes the repository's method with an instrumented
file reader in an isolated class. It never reads the path named in the
example. Swapping arguments to `File.join` and dropping `to_s` both
preserve the example's line number but change the trace. Swapping the
arguments to `byteslice` changes the line number.

This reader is limited to the trusted repository example and its call
grammar. It leaves the separate file verifier's restrictions intact.
The regular run uses the same planner directly to keep the test fast.
The optional full run copies the library, RBS and Steepfile and invokes
the real CLI with `--write --checker steep`.

```sh
bundle exec ruby verification/locals/line_of.rb --steep
bundle exec ruby verification/locals/line_of.rb --certificate > /tmp/LineOf.lean
diff -u verification/lean/LineOf.lean /tmp/LineOf.lean
```

## When two reads allocate two objects

A mutable string illustrates why immediate use matters.

```ruby
text = "Tea"
text << "!"
text
```

Replacing each read with the literal produces `"Tea" << "!"` followed
by a second `"Tea"`. On CRuby the method then returns `"Tea"` instead of
`"Tea!"`. Steep had accepted both versions with return type String.

[Allocation.lean](../lean/Allocation.lean) instantiates the receiver model
with references into a heap. Evaluating a mutable string literal
allocates a fresh cell. Append updates just the receiver's cell.
`mutation_lost` proves the returned contents differ for every starting
heap and every nonempty suffix. `identity` shows how two reads of the
local share a reference while two allocations yield distinct references.
The proof concerns this heap model. It does not formalize Ruby's parser,
string freezing, iteration or the planner's decision procedure.

[allocation.rb](../locals/allocation.rb) compares the original and expanded
programs independently on CRuby. It checks that the actual planner
refuses the append case, an identity comparison and a single block
read evaluated twice, leaving Ruby and RBS unchanged. An immediate
`text.upcase` and a frozen-literal identity comparison are the positive
controls. The latter checks CRuby's behavior on this input.

## When method inlining repeats a literal argument

A method evaluates its argument once. Inlining may substitute the same
literal at every use of the parameter. Under mutable string semantics,
these expressions distinguish the two programs for `text = "Tea"`.

| Body | Call | Expanded |
| --- | --- | --- |
| `text.equal?(text)` | true | false |
| `(text << "!") + text` | Tea!Tea! | Tea!Tea |
| `Array.new(2) { text }.uniq(&:object_id).length` | 1 | 2 |

[LiteralSharing.argument_iff](../lean/LiteralSharing.lean) compares the identity
seen at each of an arbitrary number of dynamic reads. Substitution
preserves the sequence exactly when the literal is interned by the
model's freezing rule or the body reads the parameter at most once.
The number of reads is an input. The model ignores unused allocations
and other operations between reads. It assumes the descriptor, including
encoding and freezing, stays the same.

[Allocation.append_argument](../lean/Allocation.lean) separately covers the
destructive append for any initial heap and nonempty suffix. Both
expressions start the concatenation with the updated string. Only the
original reads the update again for the right operand.

[allocation.rb](../locals/allocation.rb) runs the three mutations on CRuby and
checks that the CLI refuses the inlines without changing Ruby or RBS.
One immediate use and a frozen argument pass. The planner counts reads
of the corresponding binding. It treats a read in a block, lambda or
loop as potentially repeated, even when a particular input would run
that code only once. This is a conservative syntax check. The theorem
does not infer the dynamic read count from Ruby code.

## Copying a literal from a method body

A method that simply returns `"Tea"` evaluates that literal once per
invocation. Inlining it into a file with different directives can change
the returned object's mutability or encoding. A caller that appends to
the result may now get a FrozenError.

[LiteralSharing.body_iff](../lean/LiteralSharing.lean) models an arbitrary
sequence of callers. Each site supplies the descriptor of the string it
would return. The returned values, identities and allocation state agree
for all sequences exactly when the descriptors agree at every site.
A one-call sequence suffices to expose any difference. The model assumes
fresh mutable allocations and interning of frozen strings by descriptor.

[inline_body.rb](../calls/inline_body.rb) generates two callers, one in the
defining file and one in another file. It runs the actual inline on
CRuby fixtures and records the bytes, encoding and frozen flag at each
site. It replays the theorem for the two compatible edits, including
a multibyte literal. For three refused edits it checks unchanged files
and replays a proof that the proposed expansion fails the criterion.
These cover both directions of a change in freezing and UTF-8 to binary.

The planner uses Prism on the complete edited bytes of each receiving
file. It compares a static string in the definition with its copy, and
a string argument with its substitution in the same file. It also
checks forced encoding flags, so it can reject more than the runtime
descriptor model. A separate regression combines `"紅茶" + name` and
the argument `"Thé"` at multiple calls. A heredoc extends outside the
expression's source range and is refused. The theorem assumes that the
observed descriptor at a site is constant across invocations. It does
not derive the descriptor from Ruby source, model interpolation effects
or establish the entire method's behavior.

## Preserving argument evaluation in a call edit

Consider `pair(left::NAME, right::NAME)`. Both parents log a call and
return the class `Tea`, whose `NAME` is `"tea"`. The second parent can
also raise after logging. The signature accepts both arguments as strings.

| Edit | Original outcome and log | Changed outcome and log |
| --- | --- | --- |
| Reorder both arguments and parameters | tea, left right | tea, right left |
| Reorder when right raises | ArgumentError, left right | ArgumentError, right |
| Drop the unused second parameter when right raises | ArgumentError, left right | tea, left |
| Inline the body `a + a` | teatea, left right | teatea, left left |

[ArgumentOrder.lean](../lean/ArgumentOrder.lean) uses `Receiver.step` to stop at
the first exception, preserving its state. The `swap_iff` theorem asks
when a swap preserves *every* continuation, including a method with
effects of its own. It suffices and is necessary to compare the two
argument values in their original parameter order and the resulting
state, or the exception and its state. A successful, effect-free argument
whose value is independent of state can cross an arbitrary computation.
It can also be dropped if unused. A read that leaves state unchanged but
returns a different value after the other computation lacks this guarantee.

[argument_order.rb](../calls/argument_order.rb) runs these programs and proposed
mutations on CRuby. It checks that the actual CLI refuses all four writes,
leaving the Ruby and RBS files intact. It also checks two successful edits,
swapping a literal past a raising argument and dropping a static constant.
The proof models the parent effects explicitly and assumes an inert
constant lookup in this fixture. It does not derive effects from Ruby
source or establish that every expression the planner accepts is stable.

## When a read changes across a call

The [tea fixture](../../test/fixtures/tea/lib/ticket.rb) has one
assignment hidden in the body of a closure.

```ruby
name = "tea"
change = -> { name = "jam"; Tea.new }
pair(name, change.call)
```

The original method returns `"tea"`. Reordering the parameters and
arguments, or moving the method to `Tea` with the second parameter as
receiver, changes the result to `"jam"`. The assignment runs once in
every program. [The Ruby experiment](../calls/argument_read.rb) uses TracePoint
to check that the local ends as `"jam"` in each. The difference is
which value reached the method.

For a nonthrowing read that leaves state alone, [`read_swap_iff`](../lean/ArgumentOrder.lean)
specializes the argument theorem. Reordering preserves all continuations
exactly when **each successful evaluation** of the other argument leaves
the read's value unchanged. If it raises, both orders retain the same
exception and state. The planner conservatively refuses the raising
example as well. It does not infer that a closure always raises.

The shared check uses Prism's lexical depth to connect a captured write
to the binding being read, even across sibling closures. A shadowing
parameter is distinct. Direct writes in the other argument, instance
variable reads and visible uses of binding inspection can also block an
edit. A closure writing an unrelated name and a literal crossing the
closure both remain eligible in the experiment.

The theorem models the value of a read, which can be an object reference.
It assumes an uneventful read, the same computation in both orders and
the same continuation after rebinding the parameters. The fixture uses
the label text as the observation and treats the returned Tea as a token.
The theorem does not prove the Prism analysis, dispatch after moving a
method, or the stability of Ruby bindings exposed through reflection,
concurrent writes or native code.

## Substituting a local into a block

`pair(name)` takes a snapshot of the value in `name`. Suppose the
parameter is `a` and the body is `["jam"].map { |name| a }.first || ""`.
Substituting the caller's spelling changes the read to a block parameter.
Even when the binding stays the same, the read can occur after a write
made by a closure. A returned lambda may defer it until the next
assignment in the caller. In the other direction, a block assigning to a
method parameter may start writing to the caller's local.

[ArgumentOrder.block_read_iff](../lean/ArgumentOrder.lean) extends the read-swap
criterion to one string-valued block binding. It quantifies over all
values of the block parameter and all continuations. On every successful
intervening computation, the binder must leave the name free and the
value at that name must stay the same. On an exception the read is
unobservable. `block_write_iff` characterizes when assigning to a
caller's binding preserves the whole local table. Only assigning its
existing value can do so.

[inline_binding.rb](../calls/inline_binding.rb) compares four refused expansions
and two written edits on CRuby. It uses Prism on the expansion to replay
the block name cases and the captured write in Lean. The delayed reads
exercise the shared-state model separately. The planner checks lexical
scope and possible writes conservatively. For a read in a closure it
also considers assignments after the call, even when a particular block
runs immediately. A leading receiver still evaluates before body effects.

The model assumes ordinary reads and the same intervening computation.
It does not establish the parser's binding decisions or cover reflection,
concurrency, arbitrary closure lifetimes or the rest of Ruby's control flow.

## When a copied call becomes a local read

Inside `pair(a)`, `name + a` can call the method `name`. If the caller
already has a local named `name`, copying the body can replace that
method call with a local read. A missing call can suppress an exception
or a side effect even when both values are the same string.

[Receiver.NameUse.preserves_iff](../lean/Receiver.lean) considers a zero-argument
send to self and two possible replacements, a send or a local read.
For all models, locals and states, evaluation agrees exactly when the
replacement sends the same name. Necessity uses a model that logs the
message but returns the same value as a local. `skipped_error` separates
a raising send from a successful local read.

[inline_send.rb](../calls/inline_send.rb) compares the result and a counter on
CRuby, then replays the proof from Prism's classification of the final
expression. Four refused edits would have lost a call, including a
keyword shorthand, a suppressed exception and a case where only the
counter changed. Explicit parentheses, a self receiver and two callers
without a conflicting binding all pass.

The planner checks the copied operation at the expected byte span in
the fully edited caller. The lexical form `show(name:)` can also contain
a send, even when Prism does not flag it as a variable call. This check
assumes the same receiver and method semantics for the surviving send.
It does not prove dispatch, argument binding or full Ruby evaluation.

## Preserving the key of a shorthand argument

When `name` is a local, the token `name:` supplies both a label and a
value. Replacing it entirely can turn `show(name:)` into `show(label)`.
A signature such as `(?String, ?name: String) -> String` accepts both
forms. The latter call silently selects the default for `name`.

[ArgumentOrder.supplied_iff](../lean/ArgumentOrder.lean) models one supplied
value as a lookup by position, keyword or hash key. The lookups agree
for all consumers exactly when both the role and the value agree.
`lost_keyword` shows how passing the same value positionally changes
the result of a keyword lookup with a distinct default.

[inline_keyword.rb](../calls/inline_keyword.rb) checks the actual output of
`inline` and `inline-local` on a variable, a literal, an explicit keyword
and a hash shorthand. It extracts the argument roles from Prism and
replays the proof for an arbitrary common value. CRuby checks the
fixture's observed result and the identity of the variable passed in.
Six positional mutations select the default despite the unchanged value.

Both planners recognize the implicit read in Prism and insert the
replacement after the colon. The proof assumes the value is preserved
independently. It does not model splats, duplicate keys, multiple
arguments or the evaluation of defaults.

## When the parent of a constant path runs code

The parent of `provider::VALUE` can be a method call. Inlining
`text = provider::VALUE` at both reads in `text + text` calls
`provider` twice. Even a single read can move another operation.

```ruby
text = value
provider::VALUE + text
```

Inlining `text` here evaluates `provider` before `value`. Extracting
`value` from `provider::VALUE + value` changes the order in reverse.

[ConstantParent.lean](../lean/ConstantParent.lean) records the two calls in a
trace while abstracting away string contents. It assumes the constant
selection itself is stable. The computed parent changes both the call
count and the order in the respective examples. An immediate use as a
receiver is still valid under the general receiver theorem.

The more general `repeated_iff` theorem compares two adjacent evaluations
with sharing the first result. The observations include both returned
values, final state and any exception. If the first evaluation succeeds,
the second must return the same value and leave that state unchanged.
This condition alone cannot justify moving a computation across another
effect.

[constant_parent.rb](../constants/constant_parent.rb) compares both programs on
CRuby. It checks that the actual inline and extract commands refuse the
three changed traces and leave the files untouched. Ordinary static paths
and an immediate receiver remain eligible. The experiment does not cover
autoloading, missing constants or redefinition of a static path.

## String constants and repeated reads

The [literal sharing experiment](../constants/literal_sharing.rb) compares the value
returned by two invocations of a shop method. Reading a constant shares a
single object. Evaluating a mutable literal twice creates separate objects.
The contents can agree even as `first.equal?(second)` changes.

[LiteralSharing.lean](../lean/LiteralSharing.lean) describes a string by its
bytes, encoding and frozen status. The model interns frozen strings by
that descriptor and assigns fresh locations to mutable strings.
`inline_iff` and `extract_iff` characterize equality in both directions
for every starting allocation index. Sharing and repeated evaluation
agree exactly when the descriptors match and the literal is frozen.
This is an assumption about interned strings, with separate CRuby checks.
The theorem does not establish freezing or encoding from source text.

The Ruby experiment exercises the real constant commands. Both a late
comment and a prose mention of the freezing directive produce mutable
strings. A real directive following a shebang produces a frozen string.
Cross-file examples also cover a mutable destination and a destination
whose encoding is binary. Identical ASCII contents can expose a different
encoding. The planner checks the parsed destination nodes before writing
an inline and may conservatively refuse different source encodings even
if an escape would force the same runtime encoding.

### Move a string constant

Run `bundle exec ruby verification/constants/constant_move.rb` from the
repository root after building the Lean library. It moves `Label::BASE`
to `Item::BASE` in two temporary projects. It reads both paths from
the client's Ruby, checks the declaration in RBS, then observes the
loaded string in CRuby. Only these generated fixtures are evaluated.
The script checks an append through one alias and a frozen string error.
It submits the actual descriptors and paths to Lean, then corrupts a
path and flips a frozen flag in each certificate.

[ConstantMove](../lean/ConstantMove.lean) reuses [LiteralSharing](../lean/LiteralSharing.lean).
Given the same initial allocation index and unrelated bindings, binding
the literal once at either path preserves the results of any list of
resolved reads passing the check, including their sharing and the final
allocation index. A single read distinguishes any two different literal
descriptors. This permits moves between two mutable files.

The argument starts after loading. It assumes a fresh destination, no
intervening rebindings, matching allocation context, and complete and
correct name resolution. Reflective access and the effects of loading
files in a different order remain outside the model. The planner checks
the inserted literal with Prism. The proof replay is a separate CI step.

The separate `move_load_iff` theorem considers the reads of this binding
on a single linear load path. Given an initially absent destination,
a shared value and successful original reads, inserting the binding
before every such read is necessary and sufficient for the same values
without an early lookup failure. Offsets refer to the original file.
The planner conservatively checks earlier reads outside method bodies,
including class initializers. Method bodies may run later. Their actual
invocation times and dependencies between files remain assumptions.

## Constant moves across inline imports

[constant_move.rb](../constants/constant_move.rb) moves a constant whose trailing
annotation continues on a second line. The same short type names
select different classes in the two files. The move resolves the
original annotation with the original file's ordered imports and
writes absolute names in the destination. Lean compares the resolved
type before the move, after the move, and after regenerating RBS. A
control with the stale short names resolves to a different type.

[class_type_arguments.rb](../signatures/class_type_arguments.rb) observes both
explicit arguments before and after a class rename. It reuses
the same positional proof and keeps the unrelated root class
binding. A stale edit changes the first argument from
`Array[::Lib::Old]` to `Array[::Old]` while the call still returns
nil. A delete of the local class is also refused.

[type_argument_context.rb](../signatures/type_argument_context.rb) verifies a
call whose explicit type comment follows the closing `end` of
the module. Expanding the alias follows the call's lexical
namespace. The original comment would resolve to a different
alias after deletion. Lean checks the observed argument with the
same positional proof and rejects the stale observation.

[type_argument_heredoc.rb](../signatures/type_argument_heredoc.rb) compares
heredoc interpolation and ordinary quoted interpolation. CRuby
returns the same string in both. Steep only attaches an argument in
the ordinary string, where expanding the alias replaces it with
`::String`. Lean checks the observed argument lists and rejects
dropping the attached argument in the ordinary string.

With Steep 2.1, the Ruby parser normalizes CRLF and the RBS
buffer keeps the original line endings. The same comment range
can point to different text after a CRLF. The editor refuses
possible explicit argument references past that boundary.
The LF and mixed-ending controls compare the resulting bytes.

[type_argument_owner_alias.rb](../signatures/type_argument_owner_alias.rb) exercises
a reopened class named through a module alias. It checks that the
explicit argument resolves to the canonical alias before the edit and
to its expansion afterward. Leaving the comment unchanged after
removing the alias produces a different resolution.

[type_argument_factory.rb](../signatures/type_argument_factory.rb) verifies seven
factory layouts. Steep's standalone parser supplies the attachment
sites and its type checker supplies the argument types. The alias
inlining preserves both the sites and the CRuby record contents.
Lean detects a moved argument even though both layouts have one site.

[inline_type_arguments.rb](../signatures/inline_type_arguments.rb) compares
four local inlinings. One activates a previously ignored comment
and another moves a type argument off its selector. The editor
refuses both, although CRuby's result and effects agree. Lean
compares Steep's observed argument lists. The two other edits
keep their attachment behavior.

[line_sensitive_local.rb](../locals/line_sensitive_local.rb) compares
the original source with an unchecked candidate and the actual
command's refusal. CRuby observes a changed location through
`__LINE__`, `caller_locations`, or a method or constant location
query. The Lean replay checks the observed line numbers against
the original and candidate bytes.

To reuse the general source-line theorem from rbs-lean, export
the observed edit and check it there.

```sh
bundle exec ruby verification/locals/line_sensitive_local.rb --emit-rbs > /tmp/TydyLocalLines.lean
cd /path/to/rbs-lean
lake build Rbs.EditTransport
lake env lean -DwarningAsError=true /tmp/TydyLocalLines.lean
```

[local_line_transport.rb](../locals/local_line_transport.rb) compares two
inlinings of a frozen multiline string used twice. Both edits
preserve the total number of lines. One keeps every observed
`__LINE__`. The other shifts a line observation between the two
reads and is refused.

Run this from the Tydy root to emit the observed edit sequence.

```sh
bundle exec ruby verification/locals/local_line_transport.rb --emit-lean > /tmp/TydyLocalLineTransport.lean
```

From a Lean project that has built `Rbs.EditTransport`, check the
proof with the following command.

```sh
lake env lean -DwarningAsError=true /tmp/TydyLocalLineTransport.lean
```

[method_location_transport.rb](../locals/method_location_transport.rb) follows
the definition reached by a literal `method(:marker).source_location`.
An early inherited definition keeps its line. A later override
changes the observed line. A Ruby alias reaches a later body with
a different name, even though the inherited `def marker` stays in
place. The replay checks that the editor writes the witnessed
inherited edit and refuses both changed observations.

Emit the Lean replay from the Tydy root.

```sh
bundle exec ruby verification/locals/method_location_transport.rb --emit-lean > /tmp/TydyMethodLocationTransport.lean
```

From the rbs-lean root, build the imported module and check the
generated proof.

```sh
lake build Rbs.EditTransport
lake env lean -DwarningAsError=true /tmp/TydyMethodLocationTransport.lean
```

[extract_type_assertion.rb](../signatures/extract_type_assertion.rb) compares
the array type and the assertion's subject before and after the
real `extract-local` edit. The old shape moved the assertion to a
local read. The inverse inline restores the source bytes, array
type and assertion subject. Lean distinguishes the old shape
and checks the CRLF control where a detached assertion would
attach after deleting a line.

[extract_type_arguments.rb](../signatures/extract_type_arguments.rb) follows an
attached argument through the extraction and inverse inlining.
Steep observes the same owner and resolved argument at all three
stages. Lean checks the restored source bytes and detects the old
extraction that left the comment behind.

[local_type_argument_pairs.rb](../signatures/local_type_argument_pairs.rb) follows
both the inner and outer calls. Extraction changes their order in
the source and keeps the resolved type at each call. A one-line
control loses the inner application. An exchange of the two types
keeps both attachments and changes what each call gets. The four
sources return the same Ruby value and effects.

The output with `--json` is one JSON object per comparison. Every
observed site appears in both versions. A `null` value records that
the site had no explicit arguments. A mismatch between the observed
type checks and the independently parsed attachment sites fails
before output. The `extract` and `inline` comparisons should
preserve the pairs. The `collapse` and `swap` comparisons should
report differences.

[same_name_type_arguments.rb](../signatures/same_name_type_arguments.rb) repeats
that comparison for two calls to `pick`. The first positional
symbols identify the roles, so source order and method name
alone cannot identify the calls. A duplicate role blocks the
observation.

The script also checks a case with two identical `pick(:same)`
expressions. With `--transport-json` it exports the measured byte
intervals and the two replacements, in application order. The
unchanged selector can be followed across both replacements. The
copied selector crosses an edited interval and needs separate
evidence. This fixture observes it as the value of the generated
assignment and checks the copied call text.

To emit the Lean replay, run this from the Tydy root.

```sh
bundle exec ruby verification/signatures/same_name_type_arguments.rb --emit-lean > /tmp/TydySameNameArguments.lean
```

Run the next command from a Lean project that has built
`Rbs.EditTransport` and `Rbs.TypeArgumentPairs`.

```sh
lake env lean -DwarningAsError=true /tmp/TydySameNameArguments.lean
```

[block_type_arguments.rb](../signatures/block_type_arguments.rb) compares the
type argument lists observed by Steep around two symbol-to-block
edits. The attached type argument stays attached and the detached
comment remains detached. The previous collapsed layout loses
the first observation and introduces the second. CRuby executes
the before and after Ruby code on the same array. Lean checks
the observed argument lists and rejects both layout changes.

[symbol_proc.rb](../calls/symbol_proc.rb) checks the runtime side of a
symbol-to-block edit. [SymbolProc.lean](../lean/SymbolProc.lean) proves
that singleton positional yields give both forms the same sends
under ordinary symbol-proc semantics. A common dispatcher then
gets the same sequence, including the state at its first
failure. The replay checks concrete CRuby traces from the real
edit and a two-value control that forwards an extra argument.

The symbol-proc replay includes a protected method reached
through two Ruby aliases. Making the original method public
keeps both aliases protected. The command refuses the edit
and the proof checks the alias visibility after the update.

The same replay checks a project that overrides `Symbol#to_proc`.
CRuby returns a different array after the naive edit even though
the type checker accepts it. With this override in the project,
the planner refuses to expand the symbol proc.

### Constant locations with explicit `false`

[constant_location_transport.rb](../locals/constant_location_transport.rb) compares
the location observed by CRuby with the name token Prism reports for each
constant assignment. An extract and inline round trip keeps the selected
`Parent::MARKER` on line 2 while an unrelated `Tray::MARKER` moves during
extraction. The replay also checks refusals for a moved definition or a
lookup whose definition the editor cannot establish. The source line
for a multiline assignment comes from the constant name token.

Generate the optional proof from this checkout. Then build the imported
module and check the measured declaration inventory and replacement bytes
in an rbs-lean checkout.

```sh
bundle exec ruby verification/locals/constant_location_transport.rb --emit-lean > /tmp/TydyConstantLocationTransport.lean
cd /path/to/rbs-lean
lake build Rbs.ConstantLocation
lake env lean -DwarningAsError=true /tmp/TydyConstantLocationTransport.lean
```

## An early exception before an extracted index

[index_exception.rb](../locals/index_exception.rb) runs `extract-local` on
`offset()` in `Tray#value`. The receiver call runs first.

```ruby
def value
  receiver()[offset()]
end
```

The command refuses, and the Ruby and RBS bytes stay as they were.
The reason is that other code runs before the expression in its
statement. Forcing that edit by hand is a separate source:

```ruby
def value
  saved = offset()
  receiver()[saved]
end
```

On CRuby 3.4.8 both raise `RuntimeError` (`"missing receiver"`).
The original records `[:receiver]`. The forced edit records
`[:offset, :receiver]`.

The control uses a string literal, which does not run code before
the operand. The command writes the extraction and Scarp checks it.

```ruby
def value
  "tea"[offset()]
end
```

```ruby
def value
  saved = offset()
  "tea"[saved]
end
```

Both return `"t"` and record `[:offset]`. The rest of the class is
shared: `receiver` appends `:receiver` and raises, and `offset`
appends `:offset` and returns `0...1`.

On these four sources, Scarp's `check --format=json --calls` reports
no diagnostics. Each indexing call is typed as `::String#[]`, with
argument `::Range[::Integer]` and result `(::String | nil)`. That
argument is the range clause
`(::range[::int?] range) -> ::String?` at line 1417 of the core
signature Scarp loaded. The call record names the method. The
clause is the only `String#[]` overload there whose parameter is
a range. The rbs-lean replay is `script/index_exception.rb`.

`Rbs.IndexException` states the premises.

- `pure_predecessor_preserves` assumes that for every state the
  predecessor returns one value and the same state. Extraction then
  preserves the outcome, the exception and the trace.
- `failing_predecessor_skips_operand` assumes the predecessor raises.
  The original expression returns that exception and that state, and
  does not run the operand.
- `failing_predecessor_changes_error` assumes the operand, from the
  initial state, raises a different error. Extraction then raises a
  different exception.
- On the fixed `receiver` and `offset` helpers, `literal_preserves`
  is the literal control for every initial trace.
  `failing_same_outcome` keeps the exception.
  `failing_events_differ` and `failing_differs` show that the traces
  still differ. The replay rejects an observation that keeps the
  exception and drops `:offset`.

The proof does not derive the purity premise from `inert_tree?`.
Method redefinition and asynchronous exceptions are outside it.
The next mechanical check, in rbs-lean, is a safe-navigation operand,
which Ruby can skip when the receiver is nil.

From the tydy root, with `SCARP` set to the scarp binary. The
checkout `f0960e1` reads this bundle's locked rbs 4.3.0.
scarp 0.1.0 needs `SCARP_RBS_DIR` pointing at rbs 4.2.0.

```sh
bundle exec ruby verification/locals/index_exception.rb
```

From an rbs-lean checkout, with its observation bundle:

```sh
export BUNDLE_GEMFILE="$PWD/test/observations/Gemfile" BUNDLE_FROZEN=true
lake build Rbs.IndexException Rbs.IndexOverload
bundle exec ruby script/index_exception.rb
bundle exec ruby test/method/index_exception.rb
```

## An argument skipped by safe navigation

[safe_skip.rb](../locals/safe_skip.rb) runs `extract-local` on
`item&.fetch(...)`.

```ruby
def value(item)
  item&.fetch(key())
end
```

The command refuses, and the Ruby and RBS bytes stay as they were.
The reason is that `&.` may skip the expression when the receiver
is nil. Forcing that edit by hand is a separate source:

```ruby
def value(item)
  saved = key()
  item&.fetch(saved)
end
```

On CRuby 3.4.8 a nil receiver returns nil. The original records
`[]`. The forced edit records `[:key]`. With `{ tea: "cup" }` both
return `"cup"` and record `[:key]`.

The control uses a symbol, which does not run code. The command
writes the extraction and Scarp checks it.

```ruby
def value(item)
  item&.fetch(:tea)
end
```

```ruby
def value(item)
  saved = :tea
  item&.fetch(saved)
end
```

Both return nil or `"cup"` and record `[]`. `key` appends `:key`
and returns `:tea`.

Scarp's `check --format=json --calls` reports no diagnostics.
Each `fetch` is typed as `::Hash#fetch` with result
`(::String | nil)`. The argument type is `::Symbol` for `key()`
and for the saved symbol, and `::Hash::_Key` for the literal
`:tea`. The only `Hash#fetch` clause with one key and no block is
`(::Hash::_Key key) -> V` at line 1180 of the RBS 4.2.0 core.
The rbs-lean replay is `script/safe_skip.rb`.

`Rbs.SafeSkip` states the premises.

- `symbol_is_quiet` shows that the symbol argument returns one
  value and the same state after a nil receiver.
- `symbol_preserves` follows from `eager_iff`: hoisting that
  argument preserves the result and the trace for every receiver
  and every initial trace.
- `absent_skips` shows the original nil call does not run `key`.
- `forced_absent` and `absent_events_differ` show the hoist runs
  `key` and changes the trace while the result stays nil.
- `present_effect_preserves` shows a present receiver runs `key`
  once either way.
- `effect_not_quiet` shows the effectful argument is not quiet
  on nil.

The proof does not derive `symbol_is_quiet` from
`safe_symbol_argument?`. Method redefinition and asynchronous
exceptions are outside it. The next mechanical check, in
rbs-lean, is an operand of `&&` or `||`.

From the tydy root, with `SCARP` set to the scarp binary. The
checkout `f0960e1` reads this bundle's locked rbs 4.3.0.
scarp 0.1.0 needs `SCARP_RBS_DIR` pointing at rbs 4.2.0.

```sh
bundle exec ruby verification/locals/safe_skip.rb
```

From an rbs-lean checkout, with its observation bundle:

```sh
export BUNDLE_GEMFILE="$PWD/test/observations/Gemfile" BUNDLE_FROZEN=true
lake build Rbs.SafeSkip
bundle exec ruby script/safe_skip.rb
bundle exec ruby test/method/safe_skip.rb
```

## Short-circuit operands

[short_circuit.rb](../locals/short_circuit.rb) runs `extract-local`
on `flag && item.fetch(...)` and `flag || item.fetch(...)`.

```ruby
def value(flag, item)
  flag && item.fetch(key())
end
```

The command refuses `key()` and `:tea` under both operators, and
the Ruby and RBS bytes stay as they were. The reason is that
other code runs before the expression, or may skip or repeat it.
Forcing the effectful edit by hand is a separate source:

```ruby
def value(flag, item)
  saved = key()
  flag && item.fetch(saved)
end
```

On CRuby 3.4.8 a false `&&` returns false. The original records
`[]`. The forced edit records `[:key]`. A true `&&` returns
`"cup"` and records `[:key]` either way. A true `||` returns
true and records `[]`, and the hoist records `[:key]`. A false
`||` returns `"cup"` and records `[:key]` either way.

The same symbol is written when the fetch always runs.

```ruby
def value(item)
  item.fetch(:tea)
end
```

```ruby
def value(item)
  saved = :tea
  item.fetch(saved)
end
```

Both return `"cup"` and record `[]`. Scarp checks the written
edit. Forcing `saved = :tea` under `&&` or `||` also records no
events. Tydy still refuses that hoist.

Scarp's `check --format=json --calls` reports no diagnostics.
Each `fetch` is typed as `::Hash#fetch` with result `::String`.
The argument type is `::Symbol` for `key()` and for a saved
symbol, and `::Hash::_Key` for the literal `:tea`. The only
one-key clause with no block is `(::Hash::_Key key) -> V` at
line 1180 of the RBS 4.2.0 core. The rbs-lean replay is
`script/short_circuit.rb`.

`Rbs.ShortCircuit` states the premises.

- `and_false_skips` shows a false left side of `&&` does not
  run the right operand.
- `and_false_hoisted` and `and_false_differs` show hoisting an
  effectful right operand runs it and changes the trace while
  the result stays false.
- `and_true_effect` shows the path that evaluates the operand
  preserves the effect.
- `or_true_skips`, `or_true_hoisted`, and `or_true_differs` are
  the same facts for a true left side of `||`.
- `or_false_effect` is the path that evaluates the right operand.
- `pure_preserves` shows a pure right operand keeps the result
  and the trace for both operators and both flags.

The proof does not derive `pure_preserves` from the syntax of a
symbol. The left flag is an already computed boolean. Method
redefinition and asynchronous exceptions are outside it. The
next mechanical check, in rbs-lean, is a block that can run
more than once.

From the tydy root, with `SCARP` set to the scarp binary. The
checkout `f0960e1` reads this bundle's locked rbs 4.3.0.
scarp 0.1.0 needs `SCARP_RBS_DIR` pointing at rbs 4.2.0.

```sh
bundle exec ruby verification/locals/short_circuit.rb
```

From an rbs-lean checkout, with its observation bundle:

```sh
export BUNDLE_GEMFILE="$PWD/test/observations/Gemfile" BUNDLE_FROZEN=true
lake build Rbs.ShortCircuit
bundle exec ruby script/short_circuit.rb
bundle exec ruby test/method/short_circuit.rb
```

## A block that runs once per element

[block_repeat.rb](../locals/block_repeat.rb) compares `key()`
before `items.map` with `key()` inside the block.

```ruby
def many(items)
  saved = key()
  items.map do |item|
    item.fetch(saved)
  end
end
```

`inline-local` refuses. The read is in the block and the value
runs code. The files stay unchanged. The forced edit is the
body that calls `key()` on each element:

```ruby
def many(items)
  items.map do |item|
    item.fetch(key())
  end
end
```

On CRuby 3.4.8 one element returns `["cup"]` and records
`[:key]` for both forms. Two elements return `["cup", "cup"]`.
The inside form records `[:key, :key]`. The outside form
records `[:key]`. `extract-local` of `key()` on its own line
inside the block writes `saved = key()` there, and two elements
still record `[:key, :key]`.

The pure operand is read once, outside a block.

```ruby
def once(item)
  saved = :tea
  item.fetch(saved)
end
```

`inline-local` writes `item.fetch(:tea)`. Both return `"cup"`
and record nothing. Scarp checks that edit.

Scarp's `check --format=json --calls` reports no diagnostics.
`map` is `::Array#map` with result `::Array[::String]`, the
block clause `[T] () { (E item) -> T } -> ::Array[T]` at line
1288. Each `fetch` is `::Hash#fetch` returning `::String`, the
single-key clause at line 1180. The rbs-lean replay is
`script/block_repeat.rb`.

`Rbs.BlockRepeat` states the premises.

- `repeated_length` shows the inside trace has one `:key` per
  element, including zero.
- `one_agrees` shows one element matches computing `key()` once
  before the block.
- `two_values` and `two_events` show two elements return the
  same cups and not the same events.
- `two_differs` is that pair of samples.
- `pure_preserves` shows a symbol contributes an empty trace
  for every count.
- `drop_one_fails` rejects two cups that keep only one `:key`.

The count is the number of times the body appends. It is not
derived from Prism. Method redefinition and asynchronous
exceptions are outside the proof. The next mechanical check,
in rbs-lean, is `next`.

From the tydy root, with `SCARP` set to the scarp binary. The
checkout `f0960e1` reads this bundle's locked rbs 4.3.0.
scarp 0.1.0 needs `SCARP_RBS_DIR` pointing at rbs 4.2.0.

```sh
bundle exec ruby verification/locals/block_repeat.rb
```

From an rbs-lean checkout, with its observation bundle:

```sh
export BUNDLE_GEMFILE="$PWD/test/observations/Gemfile" BUNDLE_FROZEN=true
lake build Rbs.BlockRepeat
bundle exec ruby script/block_repeat.rb
bundle exec ruby test/method/block_repeat.rb
```

## An iteration that uses next

[next_skip.rb](../locals/next_skip.rb) compares `key()` after
`next` with `key()` before it.

```ruby
def many(items)
  items.map do |item|
    next "" if item.nil?
    item.fetch(key())
  end
end
```

`extract-local` writes `saved = key()` still after `next`.
Scarp checks that edit. A nil element returns `[""]` and records
nothing, before and after the extract. A present hash returns
`["cup"]` and records `[:key]`.

The forced edit moves the call before `next`:

```ruby
def many(items)
  items.map do |item|
    saved = key()
    next "" if item.nil?
    item.fetch(saved)
  end
end
```

`inline-local` refuses. Other code runs between the assignment
and the read. The files stay unchanged. The nil element still
returns `[""]` and now records `[:key]`. The present hash returns
`["cup"]` with `[:key]`, as it did with the call after `next`.

The pure operand is read once, and `next` cannot skip it.

```ruby
def once(item)
  saved = :tea
  item.fetch(saved)
end
```

`inline-local` writes `item.fetch(:tea)`. Both return `"cup"`
and record nothing. Scarp checks that edit.

Scarp's `check --format=json --calls` reports no diagnostics.
`map` is `::Array#map` with result `::Array[::String]`, the
block clause `[T] () { (E item) -> T } -> ::Array[T]` at line
1288. Each `fetch` is `::Hash#fetch` returning `::String`, the
single-key clause at line 1180. A literal `:tea` prints as
`::Hash::_Key`. `key()` and a saved local print as `::Symbol`.
The rbs-lean replay is `script/next_skip.rb`. The checkout
`f0960e1` and scarp 0.1.0 agree.

`Rbs.NextSkip` states the premises.

- `skip_quiet` shows the skipped iteration has an empty trace.
- `run_effect` shows the completed iteration records `:key` and
  returns the cup.
- `skip_hoist` shows the call before `next` keeps the empty
  result and records `:key`.
- `skip_differs` is that pair of samples.
- `run_same` shows the completed iteration agrees either way.
- `pure_preserves` shows a symbol contributes an empty trace on
  the skipped iteration and on the completed one.
- `added_event_fails` rejects a skipped `[""]` that adds `:key`.

The skip is this iteration's sample. It is not derived from
Prism. An `ensure` after `next` still runs, and this proof has
none. Method redefinition and asynchronous exceptions are
outside the proof. The next mechanical check, in rbs-lean, is
the shared call-site inventory on tydy's extract and inline
round trip.

From the tydy root, with `SCARP` set to the scarp binary. The
checkout `f0960e1` reads this bundle's locked rbs 4.3.0.
scarp 0.1.0 needs `SCARP_RBS_DIR` pointing at rbs 4.2.0.

```sh
bundle exec ruby verification/locals/next_skip.rb
```

From an rbs-lean checkout, with its observation bundle:

```sh
export BUNDLE_GEMFILE="$PWD/test/observations/Gemfile" BUNDLE_FROZEN=true
lake build Rbs.NextSkip
bundle exec ruby script/next_skip.rb
bundle exec ruby test/method/next_skip.rb
```

## A call inventory for an extract and an inline

[call_site_inventory.rb](../signatures/call_site_inventory.rb) extracts
`pick()` from the argument of `use`, then inlines the local.

```ruby
def value
  use( # $ Symbol
    pick() # $ String
  )
end
```

`extract-local` writes `saved = pick() # $ String` and leaves
`use( # $ Symbol` on the call that remains. Scarp checks that edit.
`inline-local` restores the original bytes, and Scarp checks that
edit too. Both programs call `use` and `pick`. CRuby returns `:tea`
and records `[:pick, :use]` before the extract, after it, and on
the one-line form `use(pick()) # $ String`. That form puts the
comment on `use`, so `pick` has no explicit arguments.

Scarp's `check --format=json --calls` reports no diagnostics.
`pick` is `::Tray#pick` returning `::Symbol`. `use` is
`::Tray#use` returning `untyped`. The call JSON does not carry
the `# $` application. The rbs-lean replay is
`script/type_argument_inventory.rb`. The checkout `f0960e1` and
scarp 0.1.0 agree.

`Rbs.TypeArgumentInventory` states the premises.

- `preserved_iff` shows preservation is the links being the calls
  and the arguments agreeing, including an omission.
- `bijection_complete` shows a permutation of the calls names
  every call.
- `dropped_call` and `dropped_pick` show a pairing that leaves
  out `pick` is a coverage failure.
- `reused_pick` shows writing the other program's omitted `pick`
  onto this program, which still has `String`, is a difference.
- `other_program` shows these links do not cover a program that
  makes `keep` instead of `pick`.
- `crossed_identities` shows naming `use` twice is not a
  correspondence.
- `round_preserved` is the extract and the inline.

The calls here are the method names, and each name occurs once.
The proof does not read Prism and does not resolve the comment
to a type Scarp selected. Method redefinition and asynchronous
exceptions are outside the proof. The next mechanical check, in
rbs-lean, is two `pick` calls distinguished by an argument role.

From the tydy root, with `SCARP` set to the scarp binary. The
checkout `f0960e1` reads this bundle's locked rbs 4.3.0.
scarp 0.1.0 needs `SCARP_RBS_DIR` pointing at rbs 4.2.0.

```sh
bundle exec ruby verification/signatures/call_site_inventory.rb
```

From an rbs-lean checkout, with its observation bundle:

```sh
export BUNDLE_GEMFILE="$PWD/test/observations/Gemfile" BUNDLE_FROZEN=true
lake build Rbs.TypeArgumentInventory rbs-check
bundle exec ruby script/type_argument_inventory.rb
bundle exec ruby test/method/type_argument_inventory.rb
```

## Two pick calls distinguished by a role

[pick_roles.rb](../signatures/pick_roles.rb) extracts `pick(:inner)`
from the argument of `pick(:outer)`, then inlines the local.

```ruby
def value
  pick(:outer, # $ Symbol
    pick(:inner) # $ String
  )
end
```

`extract-local` writes `saved = pick(:inner) # $ String` and leaves
`pick(:outer, # $ Symbol` on the outer call. Scarp checks that edit.
`inline-local` restores the original bytes, and Scarp checks that
edit too. The sites are `outer` and `inner`. Both keep `Symbol` on
`outer` and `String` on `inner`.

CRuby returns `:inner` and records `[:inner, :outer]` before the
extract, after it, and when the inner comment is changed to
`Symbol`. That copy keeps both calls and both results. It gives
`inner` the arguments that belonged to `outer`.

Scarp's `check --format=json --calls` reports no diagnostics.
Both calls are `::Tray#pick` returning `::Symbol`. One has
argument types `::Symbol` and `::Symbol`. The other has
`::Symbol`. The role and the `# $` application are not in the
call JSON. The rbs-lean replay is `script/type_argument_role.rb`.
The checkout `f0960e1` and scarp 0.1.0 agree.

`Rbs.TypeArgumentRole` states the premises.

- `duplicate_method` shows one method name repeated is not two
  sites.
- `method_name_drops_role` and `method_name_only` show a pairing
  that only names `pick` drops `outer` and `inner`.
- `roles_preserved` is the extract and the inline.
- `copied_arguments` shows copying `Symbol` onto `inner` is a
  difference at `inner`, from `String` to `Symbol`.

The roles here are different symbols. The proof does not read
the symbol from Prism and does not resolve the comment to a
type Scarp selected. A repeated role is outside the proof.
Method redefinition and asynchronous exceptions are outside
it. The next mechanical check, in rbs-lean, is two
`pick(:same)` calls, identified by the selector's place.

From the tydy root, with `SCARP` set to the scarp binary. The
checkout `f0960e1` reads this bundle's locked rbs 4.3.0.
scarp 0.1.0 needs `SCARP_RBS_DIR` pointing at rbs 4.2.0.

```sh
bundle exec ruby verification/signatures/pick_roles.rb
```

From an rbs-lean checkout, with its observation bundle:

```sh
export BUNDLE_GEMFILE="$PWD/test/observations/Gemfile" BUNDLE_FROZEN=true
lake build Rbs.TypeArgumentRole rbs-check
bundle exec ruby script/type_argument_role.rb
bundle exec ruby test/method/type_argument_role.rb
```

## Two pick(:same) calls at different places

[pick_places.rb](../signatures/pick_places.rb) extracts the
`pick(:same)` that carries `String`. The other `pick(:same)`
carries `Symbol`.

```ruby
def value
  use(
    pick(:same) # $ String
  )
  pick(:same) # $ Symbol
end
```

`extract-local` writes `saved = pick(:same) # $ String` above
`use` and leaves `pick(:same) # $ Symbol` in place. Scarp checks
that edit. The selectors are different places in the file. One
site does not name both.

CRuby returns `:same` and records `[:same, :used, :same]` before
the extract, after it, and when the two comments are exchanged.
The exchange keeps both calls and both results.

Scarp's `check --format=json --calls` reports no diagnostics.
Both calls are `::Tray#pick` returning `::Symbol`, with one
argument of type `::Symbol`. The place and the `# $` application
are not in the call JSON. The rbs-lean replay is
`script/type_argument_place.rb`. The checkout `f0960e1` and
scarp 0.1.0 agree.

`Rbs.TypeArgumentPlace` states the premises.

- `duplicate_place` shows one place repeated is not two sites.
- `one_site_drops` and `one_selector` show a pairing that names
  only one selector drops the other.
- `places_preserved` is the extract: 229 goes with `String` and
  262 goes with `Symbol`.
- `exchanged_arguments` shows exchanging those arguments is a
  difference at the first selector.
- The retained selector's bytes stay `pick`. Offset 229 does
  not transport, because it is inside the removed span.

The offsets are the ones measured for this file. The proof does
not read them from Prism and does not resolve the comment to a
type Scarp selected. A selector the edit rewrites is outside
the proof. Method redefinition and asynchronous exceptions are
outside it. The next mechanical check, in rbs-lean, is an
extract that changes the selector spelling.

From the tydy root, with `SCARP` set to the scarp binary. The
checkout `f0960e1` reads this bundle's locked rbs 4.3.0.
scarp 0.1.0 needs `SCARP_RBS_DIR` pointing at rbs 4.2.0.

```sh
bundle exec ruby verification/signatures/pick_places.rb
```

From an rbs-lean checkout, with its observation bundle:

```sh
export BUNDLE_GEMFILE="$PWD/test/observations/Gemfile" BUNDLE_FROZEN=true
lake build Rbs.TypeArgumentPlace Rbs.EditTransport rbs-check
bundle exec ruby script/type_argument_place.rb
bundle exec ruby test/method/type_argument_place.rb
```

## A selector the extract renames

[selector_spelling.rb](../signatures/selector_spelling.rb) extracts
`pick(:same) # $ String`.

```ruby
def value
  use(
    pick(:same) # $ String
  )
  pick(:same) # $ Symbol
end
```

`extract-local` writes `saved = pick(:same) # $ String` and the use
reads `saved`. Scarp checks that edit. The selector at the use
changes from `pick` to `saved`. The moved call is still spelled
`pick`, and its comment stays `String`.

CRuby returns `:same` and records `[:same, :used, :same]` before
and after. Scarp's `check --format=json --calls` reports no
diagnostics. Both remaining `pick` calls are `::Tray#pick`
returning `::Symbol`. The checkout `f0960e1` and scarp 0.1.0 agree.

`Rbs.TypeArgumentSpelling` states the premises.

- `different_slice` shows different selector bytes are not
  preservation when the type arguments are the same.
- `pick_to_saved` is `pick` paired with `saved`, both with
  `String`.
- `same_slice` and `pick_kept` show the same bytes and the same
  arguments are preserved.

The proof compares the byte lists it is given. It does not find
the selector in Prism and does not read Scarp's return type.
Method redefinition and asynchronous exceptions are outside the
proof. The next mechanical check, in rbs-lean, is that the
comment text `String` is not Scarp's return type `::Symbol`.

From the tydy root, with `SCARP` set to the scarp binary. The
checkout `f0960e1` reads this bundle's locked rbs 4.3.0.
scarp 0.1.0 needs `SCARP_RBS_DIR` pointing at rbs 4.2.0.

```sh
bundle exec ruby verification/signatures/selector_spelling.rb
```

From an rbs-lean checkout, with its observation bundle:

```sh
export BUNDLE_GEMFILE="$PWD/test/observations/Gemfile" BUNDLE_FROZEN=true
lake build Rbs.TypeArgumentSpelling Rbs.EditTransport
bundle exec ruby script/type_argument_spelling.rb
bundle exec ruby test/method/type_argument_spelling.rb
```

## The comment text and Scarp's return type

[comment_return.rb](../signatures/comment_return.rb) extracts
`pick(:same) # $ String` and reads the comment beside Scarp's
return type.

The comment list is `String` then `Symbol` before the extract
and after it. Scarp reports `::Symbol` for both `pick` calls,
with no diagnostics. CRuby returns `:same` and records
`[:same, :used, :same]` on both sides. The checkout `f0960e1`
and scarp 0.1.0 agree.

`Rbs.TypeArgumentComment` states the premises.

- `comment_ne_reported` shows `String` is not `::Symbol`.
- `stored_comment_as_return` and `comment_stored_as_return`
  reject storing the comment as the return type while the
  Ruby result stays `same`.
- `stored_return_as_comment` and `return_stored_as_comment`
  reject storing the return type as the comment.
- `measured_kept` is the measured triple.

The proof compares the three strings it is given. It does not
parse the comment from the file and does not read Scarp's
JSON. The argument type Scarp prints is outside the proof.
Method redefinition and asynchronous exceptions are outside
it. The next mechanical check, in rbs-lean, is that argument
type beside this comment.

From the tydy root, with `SCARP` set to the scarp binary. The
checkout `f0960e1` reads this bundle's locked rbs 4.3.0.
scarp 0.1.0 needs `SCARP_RBS_DIR` pointing at rbs 4.2.0.

```sh
bundle exec ruby verification/signatures/comment_return.rb
```

From an rbs-lean checkout, with its observation bundle:

```sh
export BUNDLE_GEMFILE="$PWD/test/observations/Gemfile" BUNDLE_FROZEN=true
lake build Rbs.TypeArgumentComment
bundle exec ruby script/type_argument_comment.rb
bundle exec ruby test/method/type_argument_comment.rb
```

## The argument type is the role

[argument_role.rb](../signatures/argument_role.rb) extracts
`pick(:same) # $ String` and reads Scarp's argument type beside
the comment.

The comment list is `String` then `Symbol` before the extract
and after it. Each `pick` has one argument of type `::Symbol`
and returns `::Symbol`, with no diagnostics. CRuby returns
`:same` and records `[:same, :used, :same]` on both sides.
That `:same` is the role that was passed. The checkout
`f0960e1` and scarp 0.1.0 agree.

`Rbs.TypeArgumentArgument` states the premises.

- `comment_ne_argument` shows `String` is not `::Symbol`.
- `stored_comment_as_argument` and `comment_stored_as_argument`
  reject storing the comment as the argument type while the
  role value stays `same` and the return stays `::Symbol`.
- `stored_argument_as_comment` and `argument_stored_as_comment`
  reject storing the argument type as the comment.
- `measured_kept` is the measured four strings.

The proof compares the four strings it is given. It does not
parse the comment and does not read Scarp's JSON. It does not
derive that `T` is absent from the argument and the return.
Method redefinition and asynchronous exceptions are outside
the proof. The next mechanical check, in rbs-lean, is the
comment exchange, which must not move either printed type.

From the tydy root, with `SCARP` set to the scarp binary. The
checkout `f0960e1` reads this bundle's locked rbs 4.3.0.
scarp 0.1.0 needs `SCARP_RBS_DIR` pointing at rbs 4.2.0.

```sh
bundle exec ruby verification/signatures/argument_role.rb
```

From an rbs-lean checkout, with its observation bundle:

```sh
export BUNDLE_GEMFILE="$PWD/test/observations/Gemfile" BUNDLE_FROZEN=true
lake build Rbs.TypeArgumentArgument
bundle exec ruby script/type_argument_argument.rb
bundle exec ruby test/method/type_argument_argument.rb
```

## A comment exchange that cannot move the printed types

[comment_exchange.rb](../signatures/comment_exchange.rb) compares
the original comments, the extract, and the exchanged comments
on `[T] (Symbol, ?Symbol?) -> Symbol`.

The original and the extract list `String` then `Symbol`. The
exchange lists `Symbol` then `String`. Each `pick` still has
one argument `::Symbol` and returns `::Symbol`, with no
diagnostics. CRuby returns `:same` and records
`[:same, :used, :same]` on all three. The checkout `f0960e1`
and scarp 0.1.0 agree.

`Rbs.TypeArgumentOccurrence` states the premises.

- `subst_absent` shows substituting a parameter that does not
  occur leaves a type unchanged.
- `arguments_ignore_comment` and `return_ignores_comment` show
  any comment leaves this signature's arguments and return
  unchanged.
- `exchange_keeps_arguments` and `exchange_keeps_return` show
  two comments therefore agree.
- `changed_argument` and `changed_return` reject an inventory
  that keeps the role value `same` and changes either printed
  type.
- `printed_kept` is the measured printed types.

The model is these three constructors, not a parser of RBS,
and it does not derive Scarp's printer. Method redefinition
and asynchronous exceptions are outside the proof. The next
mechanical check, in rbs-lean, is `[T] (Symbol) -> T`, where
the comment does change the printed return.

From the tydy root, with `SCARP` set to the scarp binary. The
checkout `f0960e1` reads this bundle's locked rbs 4.3.0.
scarp 0.1.0 needs `SCARP_RBS_DIR` pointing at rbs 4.2.0.

```sh
bundle exec ruby verification/signatures/comment_exchange.rb
```

From an rbs-lean checkout, with its observation bundle:

```sh
export BUNDLE_GEMFILE="$PWD/test/observations/Gemfile" BUNDLE_FROZEN=true
lake build Rbs.TypeArgumentOccurrence
bundle exec ruby script/type_argument_occurrence.rb
bundle exec ruby test/method/type_argument_occurrence.rb
```

## A return that follows the comment

[instantiated_return.rb](../signatures/instantiated_return.rb) runs
`[T] (Symbol) -> T` with the comments `String` and `Symbol`. The
body returns the role.

Scarp prints `::String` for `String` and `::Symbol` for `Symbol`.
The argument is `::Symbol` either way. Both comments report
`Ruby::MethodBodyTypeMismatch`: the body has type `::Symbol`
because the method is declared as `T`. CRuby returns `:same` and
records `[:same]` for both. The checkout `f0960e1` and scarp 0.1.0
agree.

`Rbs.TypeArgumentInstantiation` states the premises.

- `return_follows_comment` shows substituting the comment for `T`
  makes the return that comment.
- `argument_ignores_comment` shows the argument stays `Symbol`.
- `comments_split_return` shows different comments have different
  returns.
- `kept_other_return`, `string_not_symbol`, and `symbol_not_string`
  reject keeping one return for the other while the role value
  stays `same`.

The substitution is this model, not a parser of RBS, and it does
not derive the body diagnostic. Method redefinition and
asynchronous exceptions are outside the proof. The next mechanical
check, in rbs-lean, is that the mismatch message names `::Symbol`
and `T` for both comments, so it is not the call's printed return.

From the tydy root, with `SCARP` set to the scarp binary. The
checkout `f0960e1` reads this bundle's locked rbs 4.3.0.
scarp 0.1.0 needs `SCARP_RBS_DIR` pointing at rbs 4.2.0.

```sh
bundle exec ruby verification/signatures/instantiated_return.rb
```

From an rbs-lean checkout, with its observation bundle:

```sh
export BUNDLE_GEMFILE="$PWD/test/observations/Gemfile" BUNDLE_FROZEN=true
lake build Rbs.TypeArgumentInstantiation
bundle exec ruby script/type_argument_instantiation.rb
bundle exec ruby test/method/type_argument_instantiation.rb
```

## A comment exchange that moves the printed return

[return_exchange.rb](../signatures/return_exchange.rb) puts both
comments on one `[T] (Symbol) -> T`. `pick` returns `untyped`
through `raw`, so the body is not `MethodBodyTypeMismatch`.

```ruby
def value
  use(
    pick(:same) # $ String
  )
  pick(:same) # $ Symbol
end
```

`extract-local` writes `saved = pick(:same) # $ String` above
`use`, and `inline-local` restores the original bytes. Scarp
checks both edits. The `String` call prints `::String` and the
`Symbol` call prints `::Symbol` before and after the extract.
The argument of each call stays `::Symbol`.

Exchanging the comments is a forced edit, not a command.
Scarp then prints `::Symbol` and `::String`, in that order.
CRuby returns `:same` and records `[:same, :used, :same]` for
the original, the extract, and the exchange. The checkout
`f0960e1` and scarp 0.1.0 agree.

`ReturnExchange` states the premises.

- `follows_string` and `follows_symbol` are the measured pairs.
- `exchange_moves` shows a comment that prints `"::"` plus itself
  cannot keep the other comment's return.
- `swapped_print` is `String` printed as `::Symbol`.
- `extract_keeps` is the written edit: both returns stay.
- `exchange_keeps_runtime` is the role value and the events.
- `exchange_moves_print` is the swapped returns.

The prefix is this model, not Scarp's printer, and it does not
read the comment out of the file. Method redefinition and
asynchronous exceptions are outside the proof. The mismatch
message on a body that returns `Symbol` stays the next check
in rbs-lean, and it does not change the constant-location exit
test in the plan.

From the tydy root, with `SCARP` set to the scarp binary. The
checkout `f0960e1` reads this bundle's locked rbs 4.3.0.
scarp 0.1.0 needs `SCARP_RBS_DIR` pointing at rbs 4.2.0.

```sh
bundle exec ruby verification/signatures/return_exchange.rb
```

From the tydy root, after `sh verification/check.sh build`:

```sh
lake env lean -DwarningAsError=true Audit.lean
```

The command runs inside `verification/lean`.

## The mismatch message is not the call return

[mismatch_message.rb](../signatures/mismatch_message.rb) runs the
same two comments. Both messages are:

```
Cannot allow method body have type `::Symbol` because declared as type `T`
  ::Symbol <: T
```

The message names the body `::Symbol` and the declaration `T`.
It does not name `::String`. The `String` call returns `::String`.
The `Symbol` call returns `::Symbol`. CRuby returns `:same` and
records `[:same]` for both. The checkout `f0960e1` and scarp 0.1.0
agree.

`Rbs.TypeArgumentMismatch` states the premises.

- `declared_is_parameter` shows the declaration in the message is `T`.
- `body_matches_symbol_return` and `body_is_not_string_return` show
  the body matches only the `Symbol` call's printed return.
- `one_message_two_returns` shows one message cannot be both
  printed returns.
- `reading_body_as_return` and `string_call_is_not_the_body` reject
  reading the body as the `String` call's return while the role
  stays `same`.
- `symbol_call_matches_the_body` is the `Symbol` call, which does
  match.

The fields are parsed from this message. The proof does not locate
the diagnostic. Method redefinition and asynchronous exceptions are
outside the proof. The following section records that range.

From the tydy root, with `SCARP` set to the scarp binary. The
checkout `f0960e1` reads this bundle's locked rbs 4.3.0.
scarp 0.1.0 needs `SCARP_RBS_DIR` pointing at rbs 4.2.0.

```sh
bundle exec ruby verification/signatures/mismatch_message.rb
```

From an rbs-lean checkout, with its observation bundle:

```sh
export BUNDLE_GEMFILE="$PWD/test/observations/Gemfile" BUNDLE_FROZEN=true
lake build Rbs.TypeArgumentMismatch
bundle exec ruby script/type_argument_mismatch.rb
bundle exec ruby test/method/type_argument_mismatch.rb
```

## The mismatch range is the method name

[mismatch_range.rb](../signatures/mismatch_range.rb) runs both
comments. Scarp's columns are zero-based, and the end column is
exclusive. Line 6, columns 6 to 10, is `pick` in `def pick`.
Line 11, columns 4 to 15, is the call `pick(:same)`.

Both comments report `Ruby::MethodBodyTypeMismatch` on the
definition span, with context method `pick`. The `String` call
prints `::String` and the `Symbol` call prints `::Symbol`.
CRuby returns `:same` and records `[:same]` for both. The
checkout `f0960e1` and scarp 0.1.0 agree.

`MismatchRange` states the premises. The same spans are
`Rbs.MismatchPlace` in rbs-lean (`placed_on_call`).

- `definition_is_not_call` is the measured pair of spans, with
  the role value `same`.
- `reading_definition_as_call` stores the definition span as
  the call.
- `distinct_place` is any diagnostic span that is not the
  claimed call.
- `role_first` reports a changed role before the spans.

The numbers are the ones measured for this file. The proof does
not read them from the bytes. Method redefinition and
asynchronous exceptions are outside the proof. The next
mechanical check is a line inserted above `def pick`: the
diagnostic line moves and the printed return stays. It does not
change the constant-location exit test in the plan.

From the tydy root, with `SCARP` set to the scarp binary. The
checkout `f0960e1` reads this bundle's locked rbs 4.3.0.
scarp 0.1.0 needs `SCARP_RBS_DIR` pointing at rbs 4.2.0.

```sh
bundle exec ruby verification/signatures/mismatch_range.rb
```

From the tydy root, after `sh verification/check.sh build`:

```sh
lake env lean -DwarningAsError=true Audit.lean
```

The command runs inside `verification/lean`.

## A blank line moves the mismatch

[mismatch_shift.rb](../signatures/mismatch_shift.rb) inserts one
blank line above `def pick`. The diagnostic moves from line 6 to
line 7. Columns 6 and 10 still name `pick`. The call moves from
line 11 to line 12. `String` prints `::String` and `Symbol`
prints `::Symbol` on both layouts. CRuby returns `:same` and
records `[:same]` for each. The checkout `f0960e1` and scarp
0.1.0 agree.

`MismatchShift` states the premises. The same lines are
`Rbs.MismatchShift` in rbs-lean (`stale_string`, `line_moves`).

- `one_step` shows a line plus one is a different line.
- `line_moves` and `columns_stay` are the measured spans.
- `string_shifts` and `symbol_shifts` keep the printed returns.
- `stale_string` keeps line 6 after the insertion while the
  role value stays `same`.

The numbers are the ones measured for this file. The proof does
not read them from the bytes. It does not change the
constant-location exit test in the plan.

From the tydy root, with `SCARP` set to the scarp binary. The
checkout `f0960e1` reads this bundle's locked rbs 4.3.0.
scarp 0.1.0 needs `SCARP_RBS_DIR` pointing at rbs 4.2.0.

```sh
bundle exec ruby verification/signatures/mismatch_shift.rb
```

From the tydy root, after `sh verification/check.sh build`:

```sh
lake env lean -DwarningAsError=true Audit.lean
```

The command runs inside `verification/lean`.

## A blank line below the method leaves the mismatch

[mismatch_gap.rb](../signatures/mismatch_gap.rb) inserts one
blank line after `def pick` and before the call. The diagnostic
stays on line 6, columns 6 to 10. The call moves from line 11
to line 12. `String` prints `::String` and `Symbol` prints
`::Symbol` with and without the gap. CRuby returns `:same` and
records `[:same]` for each. The checkout `f0960e1` and scarp
0.1.0 agree.

`MismatchGap` states the premises. The same lines are
`Rbs.MismatchGap` in rbs-lean (`reading_a_move`, `call_moves`).

- `diagnostic_stays` is line 6 after the blank line, with the
  role value `same`.
- `reading_a_move` stores line 7.
- `call_moves` is the call, from line 11 to line 12.
- `not_the_call` keeps the diagnostic off the call's new line.

The numbers are the ones measured for this file. The proof does
not read them from the bytes. It does not change the
constant-location exit test in the plan.

From the tydy root, with `SCARP` set to the scarp binary:

```sh
bundle exec ruby verification/signatures/mismatch_gap.rb
```

## A sibling constant moves with RATE

[sibling_line.rb](../constants/sibling_line.rb) declares `OTHER`
under `RATE` and asks `Tea.const_source_location(:OTHER)`.

`move-constant Tea::RATE Jam` and `inline-constant Tea::RATE`
both write, and Scarp checks them. The query does not name
`RATE`, so the literal-name refusal does not apply. CRuby
reports line 5 before either edit, line 6 after the move, and
line 4 after the inline. `value` stays 7. The checkout
`f0960e1` and scarp 0.1.0 agree.

`SiblingLine` states the premises.

- `changed_line` shows a different line is not preservation
  while the value stays.
- `move_shifts` is 5 to 6, and `inline_shifts` is 5 to 4.
- `same_line` is the unedited pair.
- `move_delta` and `inline_delta` are those steps.

The lines are the ones measured for this file. The proof does
not read them from the bytes. It does not change the
constant-location exit test in the plan.

From the tydy root, with `SCARP` set to the scarp binary. The
checkout `f0960e1` reads this bundle's locked rbs 4.3.0.
scarp 0.1.0 needs `SCARP_RBS_DIR` pointing at rbs 4.2.0.

```sh
bundle exec ruby verification/constants/sibling_line.rb
```

From the tydy root, after `sh verification/check.sh build`:

```sh
lake env lean -DwarningAsError=true Audit.lean
```

The command runs inside `verification/lean`.

## Receiver-only include stays refused

`include Mixin` inside `Tray`, with `MARKER` in `Mixin` and in
`Parent`, makes both lookups select `Mixin`
(`receiver_include_agrees`). `extract-local` still writes nothing,
because the fragment does not check the included declaration's
line. Scarp checkout `f0960e1` checked the calls.

```jsonl
{"blocker":{"path":"lib/tray.rb","line":12,"reason":"cannot identify the declaration for const_source_location in lib/tray.rb (const_get selects Mixin, const_source_location selects Mixin)","fix":"keep the source line positions unchanged"}}
{"result":{"local":"saved","at":"lib/tray.rb:12","edits":0,"blockers":1,"verdict":"refused"}}
```

A dynamic `include`, a reopening, and `autoload` keep the plain
refusal. An include on an ancestor stays outside this decision.

## The prepend refusal names both owners

`extract-local` on `::Tray.const_source_location(:MARKER)`, with
`prepend Mixin` on `Parent` and `MARKER` in both, writes nothing.
Scarp checkout `f0960e1` checked the calls. The blocker is:

```jsonl
{"blocker":{"path":"lib/tray.rb","line":12,"reason":"cannot identify the declaration for const_source_location in lib/tray.rb (const_get selects Mixin, const_source_location selects Parent)","fix":"keep the source line positions unchanged"}}
{"result":{"local":"saved","at":"lib/tray.rb:12","edits":0,"blockers":1,"verdict":"refused"}}
```

`include Mixin` on `Tray` keeps the plain refusal and writes nothing:

```jsonl
{"blocker":{"path":"lib/tray.rb","line":12,"reason":"cannot identify the declaration for const_source_location in lib/tray.rb","fix":"keep the source line positions unchanged"}}
{"result":{"local":"saved","at":"lib/tray.rb:12","edits":0,"blockers":1,"verdict":"refused"}}
```

`ancestor_prepend_diverges` is the split.
`receiver_include_agrees` is the include. The proof does not read
`ancestors` from Ruby. An include on an ancestor, a reopening, and
`autoload` stay outside.

## Two constant lookup orders

[constant_order.rb](../locals/constant_order.rb) builds both layouts.
The ancestor list is `Tray`, `Mixin`, `Parent` either way, and
`const_get(:MARKER)` returns `"from-mixin"`. Prepend on `Parent`
reports source line 5. Include on `Tray` reports source line 2.
CRuby 3.4.8.

`ConstantOrder` states the premises. The shared model is
`Rbs.ConstantLocation.ancestor_prepend_diverges` and
`receiver_include_agrees`.

The lists are the defining ancestors in `ancestors` order. The
proof does not read Ruby's ancestor array. An include on the
ancestor, a reopening, and `autoload` stay outside.

```sh
bundle exec ruby verification/locals/constant_order.rb
```
