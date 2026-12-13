# Verification experiment history

See [the Lean adoption plan](../PLAN.md) for the current decision.

The first experiments tracked which class supplied a method before and
after a rename. Later entries also track arguments, effects, local
bindings, constants and source observations.

## How to review a change

1. State the Ruby behavior, the model assumptions and the intended family.
   Obtain the expected family independently of the rename plan.
2. Prove the executable test agrees with the specification. Check proof
   dependencies and test the JSON interface on malformed input.
3. Exercise a real rewrite on a temporary app, a deliberately broken edit,
   and a refusal. For refusals compare the input files byte for byte.
4. Record the observed result and the next untested assumption here.
   See the [run instructions](experiments.md) for commands.

## First review • 2026-12-12

The proof covers a fresh destination and exact family edits along any
finite single-inheritance path. The two-class enumeration matched CRuby in
2,048 cases. Running the actual rename on the shop preserved all three
observed calls. Reverting only the gift override caused a silent fallback
to the parent. The checker caught the owner change.

The enumeration exercised lookup, while only the shop exercised the
rewriter. The next question is whether the rewriter also preserves dispatch
through an intermediate class that may omit the method.

## Second experiment • generated rewrites

- Generate a three-class shop hierarchy with all four choices of overrides
  in the child and grandchild. Keep the expected owners independent of tydy.
- Run the actual rename through Steep and observe calls on all three classes.
  Require agreement with CRuby and the Lean checker.
- Repeat with a destination collision. Check the refusal and verify no edits
  survive. Keep the cases small enough to rerun locally.

## Second review • 2026-12-12

On revision `07e3e1a`, three of the sixteen generated projects wrote unsafe
renames. Four concrete receivers changed their dispatch. A cart typed to
accept an Item could receive a Gift that inherited total and already had
price_total. Steep continued to see Item at that site on both runs.
Checking descendants in the RBS hierarchy prevented all three writes.
All twelve collisions now leave the files untouched. The four fresh
renames preserve dispatch for each of the three receiver classes.

The theorem `preserves_body` also covers calls outside the target family.
It identifies a declaration by its original owner and spelling. Its
preconditions include correct call edits and freshness along the whole path.
A direct counterexample to a stronger claim was a method returning
`__method__.to_s`. Renaming text to caption changed the result even though
the body had the same origin. The planner now refuses direct reads of
`__method__` and `__callee__` in edited definitions.

## Third review • 2026-12-12

The original dispatch check allowed an unrelated method named tax to vanish
while total became price_total. The edit validator reports table_edits.
It checks the supplied path, so the next test changed the input to that path.

Omitting Gift#price_total from RBS while defining it in checked Ruby led
to a rollback when Steep's undeclared-method diagnostic changed. Moving
that definition into a separate Ruby file outside the Steepfile hid the
diagnostic. The same rename then returned proven and changed the bill.
This makes source coverage the immediate priority.

## Fourth review • 2026-12-12

A direct Ruby definition in a reopened descendant now blocks the plan.
In the reproducer the original bill of 100 stayed 100. Previously it became
0. A different class and a singleton method with that name still allowed
the instance rename. The regression in `test/rename_test.rb` also checks
that refusal leaves the extension, the main source and the signatures
unchanged.

The guard uses the descendants known to RBS. A missing class could still
remove a receiver from consideration. The next experiment therefore moves
from checking one path to checking coverage of an independent inventory.

## Fifth review • 2026-12-12

With no Gift declaration in RBS, a separate file outside the Steepfile
can define Gift inheriting Item and overriding only price_total. The
call in Cart#bill received an Item in its signature. Renaming Item#total
to price_total returned proven and turned 100 into 0 on a Gift. After the
guard, the write was refused and the same CRuby execution still returned
100. Two regressions failed before the fix and passed afterwards. The
second has an empty intermediate subclass and a nested descendant.

The guard considers candidate names in enclosing namespaces. It may
refuse an unrelated shadowed constant and cannot resolve computed
superclasses. It contributes no proof that all receivers were found.
The next test must remove one path while leaving the program untouched.

## Sixth review • 2026-12-12

The shop's two Cart methods and two possible receivers gave four paths
after a real write. All four passed in reverse order. An omitted path
and a duplicate substituted for it both failed. A Ruby-only subclass
produced six paths against four RBS entries and failed the RBS check.
The extractor now rejects duplicate class and method declarations before
building maps. This applies to the fixture, not to all user code.

Lean connects every supplied entry to a path preserving the declaration.
No method body has appeared in that theorem yet. Before adding mixins,
change the return value while keeping all the dispatch evidence fixed.

## Seventh review • 2026-12-12

The same four paths returned 100, 100, 0 and 0 before and after the
actual rename. Replacing 100 by 0 preserved all four paths but changed
the first two results. Coverage accepted the edit. The return validator
rejected it. The extractor also refused 21 unsupported source variants.
The proof is conditional on the decoded tables and literals. It does
not trust a recorded return value as the semantics of the body.

Testing that boundary exposed a new problem. A request with both 0 and
100 for one body value passed when 100 was last and failed in reverse
order. A stream of ambiguous certificates is unsafe even with a correct
semantic check. Fix this before adding arguments.

## Eighth review • 2026-12-12

The reader now checks for duplicate properties while both occurrences
are visible. The two contradictory orders, an escaped spelling, a repeated
inventory and an ambiguous ID gave input errors. The next valid certificate
still worked. This guard is tested outside the proof.

The next gap appears when trying to replay the actual rename independently.
The fixture previously used only the original RBS and checked a transient
request. Check the rewritten signature and materialize a Lean theorem for
the actual data before adding more program forms.

## Ninth review • 2026-12-12

The real rename produced Shop.lean. Its concrete proof replayed without
Ruby or the refactoring engine. Changing only the rewritten Item price
from 100 to 0 made Lean decide that the acceptance proposition was false.
The normal fixture run now compares the reconstructed certificate with
the committed one. It also checks the rewritten signatures and rejects a
stale method name or a changed parameter. The kernel checks the supplied
facts, while the link from source to those facts remains tested in Ruby.

The constant bodies leave no dependence on input values. Next make that
dependence explicit. A forwarding error can preserve every example using
a single test value, so the next theorem needs to quantify over inputs.

## Tenth review • 2026-12-12

A direct Cart#bill forwarded price to Item#total, whose parameter was
called amount. After the actual rename, the certificate proved that
both the argument and the result equal the arbitrary integer input.
The two variable names are resolved in separate scopes. RBS and Prism
supply the arities, types and expressions. This experiment fixes the
classes, site and family to the checked fixture shape.

Changing the argument to 100 agreed at 100 but returned 100 at 7.
The checker rejected that change, a constant body and a wrong variable.
The extractor also rejected thirteen unsupported inputs. A return theorem
alone cannot distinguish reordering two evaluations of the same value.
Make their effects visible next.

## Eleventh review • 2026-12-12

In a two-argument rename both expressions produced 7 and the method
returned 7. Four edits changed the observed sequence of appends without
changing any of those integers. The validator rejected all four. CRuby
observed the changed log for each. Eleven other unsupported inputs were
refused before a certificate could be made.

The theorem relates a static summary to stateful evaluation for every
initial log. It assumes ordinary array appends. It currently evaluates
both arguments and enters the body. An exception in the first argument
would invalidate this premise, so short-circuit evaluation comes next.
The shared declaration audit checked 388 declarations in nine modules.

## Twelfth review • 2026-12-12

After a first argument appended left and raised ArgumentError, both CRuby
and the model preserved the initial log and left, with no method entry.
Changing a supported second argument to append never and raise RuntimeError
still passed. No execution reached it. Eight changes to observable behavior
failed across the normal and exceptional cases. Seventeen unsupported inputs
were refused, including an unknown operation in the second position.

This covers explicit raises of two classes under the documented assumptions.
Exception messages, handlers and arbitrary dispatch remain outside the claim.
A second transformation is now available to test how much can be proved
without modelling the behavior of each Ruby method separately.

## Thirteenth review • 2026-12-12

The first split-local certificate covers a short straight-line method.
On input " tea " both versions returned "TEA". A stale right-hand side
returned " TEA ". Lean refused both stale reads and a changed send.
Nine unsupported inputs were refused. The general proof also covers
state changes and exceptional outcomes of the same abstract calls.
The semantics cannot observe caller-local names or nontermination.

The copy, assignment and call model is reusable. The next limitation
shown by the repository's ProductCode fixture is the early return.
Exercise both branches before trying to model the conditional pop.
The proof audit and all Ruby experiments now share one local and CI
command so a new example cannot silently replace a previous control.

## Fourteenth review • 2026-12-12

The guarded split runs the predicate once. Both continuations receive
its updated state, and an exception bypasses both. Lean checks both
paths even when a particular test exercises only one. On CRuby, a nil
predicate reached upcase, while 0 and a raised ArgumentError did not.
All three behavior-changing edits and seven unsupported inputs failed
validation. This tests the abstract call contract independently of RBS.

The proof still assumes shared, terminating sends that cannot inspect
caller-local names or locations and a common pure truthiness function.
It does not prove the Prism translation correct. The next real fixture
needs two chains of sends and one conditional mutation before the final
join. Retain the state change even though the result of pop is unused.

## Fifteenth review • 2026-12-12

The shop's ProductCode#describe now has a replayable certificate. The
general theorem threads the state and result through each call, keeps
the effects of a discarded result and stops on an exception. CRuby
covered both paths of the guarded mutation, the early return and an
exception after pop mutated the array. Eight changed programs failed
validation, including a call-order change that returned the same text.
Eight unsupported inputs or edits outside the method also failed.

The unchanged surrounding bytes and RBS are checked by Ruby. The
theorem assumes common semantics for each literal argument and send.
The extractor is still tied to a fixture. Next accept ordinary files,
isolate CRuby probes to trusted fixtures and make missing evidence
visible to someone reviewing a proposed change.

## Sixteenth review • 2026-12-12

The [file verifier](../locals/check_split.rb) accepted a real split of the catalog
method and an independent Label#trim example. Both generated proofs
replayed. A stale predicate receiver, a change in captured and an RBS
edit failed separately. A Ruby file containing an executable write
left no marker. Unavailable RBS, blocks, reflection and oversized guard
expansions were reported as unsupported. One guarded effect already
duplicates its continuation, so this iteration permits only one.

A 48-character argument made Lean wrap its message mid-proposition.
Matching that text had classified a genuine counterexample as a tool
error. The disk verifier now reports a changed binding only after Lean
proves the negative result. That test passes with both short and long
names. Prism also omitted a coding=us-ascii directive from magic_comments.
The file reader now checks comment syntax in addition to the parser flag.

The extraction boundary still needs evidence from real source files.
Measure the candidate methods and rejection reasons before broadening
the fragment. Keep acquisition of evidence separate from proof replay.

## Seventeenth review • 2026-12-12

A read-only [survey](../locals/survey.rb) counted direct simple assignments at
revision `26629e9`. A method counts once if any local has two or more
writes in the method-level statement list.

| Source | Files | Methods | With writes | Repeated local | Bodies supported among those with writes |
| --- | ---: | ---: | ---: | ---: | ---: |
| Library | 59 | 739 | 378 | 4 | 0 |
| Shop | 15 | 117 | 6 | 2 | 2 |

Five names repeat in four library methods. The file restriction on
magic comments masks deeper limitations. DeleteClass#cut contains a
loop, Extract#plan_edits and Move#plan_def exceed the statement bound,
and InlineConstant#remove_statement needs instance state, an implicit
receiver, a ternary expression and a block. A read-only
`tydy split-local lib/tydy/inline_constant.rb:101 line_end` preview
reported three possible edits. Removing the header restriction alone
would still leave this split unsupported. Treating arbitrary Ruby as an
opaque call would need an account of free variables, escaping closures,
effects, nonlocal exits and observation of caller locals.

Both supported shop bodies have simple assignments. ProductCode#describe
is covered by the disk verifier. PriceTag#print_label has one assignment
and an immediate read. A direct inline is refused because of its type
assertion. On a temporary copy, drop-assertion and then inline-local both
wrote checked edits. This provides a second use of the expression model
without treating blocks or unknown expressions as opaque calls.

## Eighteenth review • 2026-12-12

On revision `1e66ad0`, PriceTag#print_label was refused a direct inline.
A temporary copy passed the real drop-assertion and inline-local commands.
[The certificate](../lean/PriceTag.lean) preserves all three outcomes by composing
a check of the preparation with a proof for concatenated receiver chains.
The file verifier also checks a direct inline on the last two stages.
The program's observable state includes a trace of the calls. Reversing
strip and upcase returned the same ordinary string but changed this trace.
The checker rejected that case, a missing or duplicated call, a stale read
and three extra edits. The tests also raised in each call and observed no
further calls. These runtime claims do not imply that deleting an arbitrary
type assertion preserves static inference.

A read-only preview of `inline-local lib/tydy/cli.rb:1160 --checker steep`
reported two edits as possible. CLI#line_of has a fresh temporary and
an immediate use, but the method calls have nested argument expressions
and multiple parameters. Moving to arbitrary opaque Ruby expressions
would hide the evaluation order of those arguments. First measure this
shape across the library and test a model of left-to-right evaluation.

## Nineteenth review • 2026-12-13

At `eae945b` the immediate-receiver shape occurred twice in 739
library methods and once in 117 shop methods. InlineLocal#own_argument?
uses a block, outside the model. CLI#line_of and PriceTag#print_label
now have proofs. In a temporary copy, the CLI wrote the line_of inline
with a successful Steep recheck. The fast planner test produced the
same proof. Seven exception probes stopped at the expected operations.
Three changed programs failed, including two with the original result
and a different trace.

The rule requires exactly one evaluation. Testing the boundary of that
assumption uncovered an unsafe real inline. A mutable string assigned
once, appended to and returned was rewritten as two separate string
literals. The planner reported a checked edit, but the return changed
from Tea! to Tea. Treating a string literal as an inert expression loses
the identity of the allocated object. Address that concrete failure
before widening the reader to cover blocks.

## Twentieth review • 2026-12-13

At `03b9822` the actual inline command returned written and checked for
three unsafe edits. A mutation became invisible, an identity comparison
changed from true to false, and a single read in a block evaluated twice
produced distinct objects. The declared return types still matched.

[The allocation model](../lean/Allocation.lean) now shows that the loss of a
nonempty append is independent of the starting heap and the literal's
contents. The repaired planner refused all three cases and left the
files unchanged. The immediate and frozen controls still passed.
These observations establish the regression without proving that every
accepted inline preserves sharing. The next assumption worth testing is
that a constant path can be repeated without repeating a computation in
its parent expression.

## Twenty-first review • 2026-12-13

At `015d9d3`, a real inline of provider::VALUE called provider twice
instead of once. Inlining a different value across that path reversed
the two method calls, and extract-local reversed them in the other
direction. Steep accepted all three writes. The new check follows the
parent of every constant path before allowing repetition or crossing
another operation. The three cases now refuse without edits. Three
static controls and one immediate receiver still pass.

[The proof](../lean/ConstantParent.lean) distinguishes adjacent duplication
from reordering. Stability on an immediate second evaluation says
nothing about effects between the reads. A separate investigation of
literal extraction found another identity problem. A comment mentioning
frozen_string_literal in prose was interpreted as a real directive by
the constant planners. Both directions changed the identity of the
strings returned on successive calls.

## Twenty-second review • 2026-12-13

A late freezing comment or a prose mention of the directive fooled
both constant planners. Extracting a mutable literal changed the
identity comparison from false to true. Inlining a mutable constant
changed it from true to false. [The two-direction model](../lean/LiteralSharing.lean)
requires the same bytes, encoding and frozen descriptor to equate a
shared object with two reads. It assumes frozen strings are interned.

The planner now reads Prism's literal flags. An inline reparses each
receiving file after applying its edits in memory, checking every
replacement. Six observed mismatches were refused without writes.
Three genuine frozen controls passed. Two additional regressions exposed
a header lost with a top-level definition and a multibyte replacement
failing partway through a write. Keeping the source header and applying
edits as bytes fixes both cases.

A move differs because it still evaluates a literal only once. It must
preserve mutability even if both source and destination are mutable.
A destination encoding and indentation of a multiline literal can also
change what callers observe. Check the proposed assignment itself.

## Twenty-third review • 2026-12-13

A checked move could turn a successful append into FrozenError or the
reverse, change UTF-8 to ASCII-8BIT, or remove spaces from the second
line of a string. All four reproduced with CRuby. The planner now parses
the proposed destination in memory, including shifts due to earlier
edits. The four moves leave Ruby and RBS untouched. Both matching
mutability controls and a same-file move still work.

[The model](../lean/ConstantMove.lean) permits one shared mutable allocation.
For arbitrary lists of resolved reads it accounts for the changed path,
unchanged unrelated bindings and the allocation index. Two actual CLI
runs pass, and four altered certificates fail. Load order and completeness
of the path inventory are still assumptions. In particular a type checker
can accept a reference before the destination file has been loaded.

An immediate risk spans several commands. Reordering arguments such as
`left::NAME` and `right::NAME` changed the prefix of the effect log before
an exception. Dropping an argument even removed the exception. Prioritize
the shared rule for evaluating these expressions before extending the
constant model to more kinds of loading.

## Twenty-fourth review • 2026-12-13

At `5ff3bb7`, `pair(left::NAME, right::NAME)` exposed four checked
edits that changed evaluation. Reordering reversed the calls. When
`right` raised, the reorder lost the first event and dropping the unused
argument suppressed the exception. Inlining a body that used only
the first argument twice also repeated its parent and skipped the
second. Inspecting the root of a constant path now guards the shared
candidate test for argument and receiver edits. All four cases refused,
and a static lookup and a literal crossing a raising call still passed.

[The argument theorem](../lean/ArgumentOrder.lean) normalizes the names of both
parameters after the swap. It characterizes preservation under arbitrary
continuations by comparing the arguments and final state or the exception
and state. Even if a read cannot change state, another argument can alter
what it reads. A closure capturing a local changed a checked reorder's
result from tea to jam. Test that distinction next. The planner currently
looks for writes directly in the argument, missing the closure body.

## Follow-up on loading a moved constant • 2026-12-13

At `20f939a` a checked move changed `COPY = BASE` in a class body to
`COPY = Item::BASE` before the destination class was declared. CRuby
raised NameError during loading. The [load theorem](../lean/ConstantMove.lean)
now characterizes the order needed for a list of successful eager reads.
The CLI rejects the early read with zero edits and accepts the opposite
class order. A method written before the insertion is deferred under an
explicit assumption. Calls during loading, autoloading and ordering
across files are still open. Preserve the priority of the captured local
experiment, then investigate whether a call during loading discharges or
violates a reported assumption.

## Twenty-fifth review • 2026-12-13

At `20f939a`, reordering a local and a closure call changed a checked
method's return from tea to jam. Moving the method to the second
parameter had the same effect. The read occurred after a write in the
closure, even though there was no assignment inside the call expression.
Both original and transformed programs finished with the binding jam.

[The new theorem](../lean/ArgumentOrder.lean) specializes the swap criterion to
a read with no effects. Only successful executions of the other argument
must preserve the read. The Ruby planners check lexical bindings and
possible writes conservatively. Both unsafe edits were refused without
writes. They also refused a reorder with a closure that always raised,
although that case preserved the state and exception. Four controls
crossing an independent read or a literal succeeded.

An independent inline experiment found another way to lose the value
originally passed. Expanding a mutable string argument changed an
identity comparison, lost a mutation visible on a second read and
created two objects from a single read inside a block. Apply the
allocation proof to argument substitution next.

## Twenty-sixth review • 2026-12-13

Before the fix, inlining a method that compared a mutable string
argument with itself changed true to false. A destructive append was
lost at the second read. A block with a single read allocated two
objects. Steep accepted all three writes. The planner now refuses
these edits. A single use and a frozen argument remain eligible.

[The identity proof](../lean/LiteralSharing.lean) compares any number of dynamic
reads under one literal descriptor. It ignores unused allocations and
assumes frozen interning. [The heap proof](../lean/Allocation.lean) covers
the changed concatenation for every nonempty appended suffix. Treating
every block as potentially repeated is conservative. A shadowing
parameter is a separate binding.

A literal already in the body can acquire a different descriptor at
the call site. Inlining Label#tea into another file changed the result
of frozen? from false to true. A second probe combining a multibyte
argument and body raised Encoding::CompatibilityError in substitution.
Check bytes and destination semantics before broadening the inline rule.

## Twenty-seventh review • 2026-12-13

A checked cross-file inline changed a returned mutable string into a
frozen one. Removing a top-level definition could also remove a leading
freezing directive and thaw the remaining literals. An argument and
body both containing multibyte characters triggered an encoding error
while building the edit.

The planner now composes bytes and checks each destination token after
reparsing all edits. [The body proof](../lean/LiteralSharing.lean) relates
agreement at each site to agreement for any sequence of invocations.
Two compatible edits preserved the results on CRuby. Three incompatible
edits left the files untouched, and their proposed expansions produced
counterexamples. This assumes a fixed descriptor for each caller.

The next gap is lexical. A closure can write a caller's local before the
inlined expression reads it. A block parameter can instead capture the
substituted name. Both real edits passed type checking and changed the
result from tea to jam. Check the two causes separately.

## Twenty-eighth review • 2026-12-13

An inline read can change at three points. A block parameter can capture
the new name. An earlier call in the body can invoke a writer. A returned
lambda can run after an assignment in the caller. In the opposite
direction, a block assigning to a captured method parameter can write
directly into the caller's local table. These four expansions all
changed the result from tea to jam.

[The binding theorems](../lean/ArgumentOrder.lean) characterize a read under
one binder and the effect of a write on the outer table. The CLI
refused all four expansions. A distinct block parameter and a writer
of an unrelated local both passed. The planner conservatively treats
blocks as potentially deferred.

A further checked inline turned the bare method call name into a local
read, changing jam! to tea!. Explicit parentheses and a self receiver
both preserved dispatch in the same caller. Check this reverse capture
at the actual replacement site next.

## Twenty-ninth review • 2026-12-13

A bare call inside an inlined method became a local read in a caller
with the same name. It changed jam! to tea!. It could also return
the same value while losing a counter increment, or skip an exception.
A shorthand keyword can hide the same send. The planner now checks the
AST at each copied byte span. All four mutations were refused, and
explicit receivers, parentheses and unshadowed callers still worked.

[The name-use theorem](../lean/Receiver.lean) gives an exact distinction between
the two expressions under arbitrary send semantics. The runtime checks
also show why checking only the result is insufficient.

A shorthand can instead denote a local parameter. Substituting its
whole span removed the keyword itself. The outer method still ran,
but its optional keyword took the default and the returned value changed
from tea to none. Test preservation of the argument's role next.

## Thirtieth review • 2026-12-13

Both inline commands treated `name:` as just a variable read. Replacing
the whole token passed a positional argument instead. The callee accepted
both forms and returned its default none instead of tea. Both planners
now insert the new expression after the colon for an implicit read.

[The new theorem](../lean/ArgumentOrder.lean) characterizes agreement of one
supplied value under every slot lookup. Eight real rewrites agreed.
Six positional mutations selected the default. The proof takes value
equality as a premise, with separate checks of identity on CRuby.

Investigating syntax-sensitive observations exposed a higher-priority
rename issue. A method referenced only under defined? was renamed with
a proven verdict and no assumptions. The reference kept its old name,
changing method to nil. Check missing evidence for that operation
before generalizing the inline experiment.

## Thirty-first review • 2026-12-13

At `ce2822f`, the CLI could report a proven rename with no assumptions
while a probe changed from method to nil. A destination probe could
also start succeeding. The shared Ruby planner now blocks a matching
name inside defined?, including a nested occurrence. Refs reports
incomplete evidence. Inline and delete also refuse the removal.

[The proof](../lean/Rename.lean) preserves unrelated availability observations
on arbitrary inheritance paths with exact table edits. Two altered
programs passed the ordinary call and table checks but failed the probe
guard. Two independent controls passed. The source-based certificate
extractor rejected four attempts to leave a probe out of the evidence.
The guard is conservative when unrelated receivers share a name.

Substitution still needs its own rule. A local set by a method send was
inlined under defined?, changing its classification and eliminating
the only execution of the send. Check both observations next.

## Thirty-second review • 2026-12-13

Substituting a literal under defined? changed local-variable to
expression. Inlining a local assigned by a method changed the
classification to method and suppressed its execution. The original
call could even have raised. The two planners now refuse four such
edits and preserve two plain local aliases.

[The operand proof](../lean/Receiver.lean) compares both classification and
execution. It covers three direct operand forms and assumes ordinary
local reads. The planner is more conservative under compound probes.
The inverse problem also occurs. Extracting a method operand to a
local introduced an extra execution, and extracting a literal changed
the reported classification. Check extraction next.

## Thirty-third review • 2026-12-13

Extracting a call from defined? forced a method that could raise.
Extracting a literal changed the result even without an effect.
Replaying [the same proof](../lean/Receiver.lean) in reverse covered a plain
local alias and three unsafe extractions. The planner refused all three
without writing either file. Four further controls moved the entire
probe or a regular call immediately before returning its result.
The proof assumes a fresh local whose presence cannot be observed.

This technique also applies to constant extraction and inlining. At
`f642326`, both commands passed the type check while interchanging
expression and constant. Check those classifications next and distinguish
the case where a new name affects another occurrence.

## Thirty-fourth review • 2026-12-13

A constant and its literal can be the same value and still have
different classifications. The constant commands now refuse twelve
such replacements, including a qualified path. The project-wide name
check already blocked a thirteenth edit that would have made a missing
constant available. Two controls preserved a nearby unrelated probe.

[The proof](../lean/Receiver.lean) characterizes equality by availability and
classification. The comparison assumes fixed namespace bindings and
omits loading effects. It can also explain two edits seen at `a31cb9f`.
Encapsulation changed an instance variable probe to a method probe.
Even an unchanged probe could see the new private reader. Check both
effects next, including an assigned variable whose value is nil.

## Thirty-fifth review • 2026-12-13

Encapsulation preserved every ordinary read in the experiment. Still,
a field probe became a method probe and two forms of a missing method
probe started succeeding. The planner refused these edits and preserved
two controls. It also rejected a nested call and a probe in a subclass
the type checker did not visit. The project-wide check is conservative
for implicit calls in unrelated classes.

[The reader proof](../lean/Receiver.lean) distinguishes an absent field from
one set to nil. It assumes a fresh private reader and stable dispatch.
An extraction at `b8b220b` also introduced a private method and changed
the result of a probe for that name. The field probe stayed intact.
Separate name introduction from rewriting a field when checking this
case next.

## Thirty-sixth review • 2026-12-13

Adding a private method by extraction preserved a field probe outside
the selected statement. Encapsulation changed that probe. Both changed
an untouched probe for the new name. The project source check now
reports the actual probe location even in a separate unchecked file.

[The proof](../lean/Receiver.lean) checks ordered lists of direct probes for
either transformation. Real commands preserved five lists and refused
five edits that changed a result. The same experiment at `8ba7eb0` found
a gap for reflection. Asking whether the receiver answers the new name
changed only when private methods were included. Check that distinction
and explicit private method queries next.

## Thirty-seventh review • 2026-12-13

For `respond_to?`, false excludes a private method. For
`private_method_defined?`, false still checks the class itself.
[The reflection proof](../lean/Receiver.lean) covers an input flag by considering
both possible truth values. Eight edits preserved the answers and eight
were refused. A separate regression protects parenthesized names and
permits a parenthesized false. Reflection is assumed to use Ruby's
standard operations with ordinary method tables.

An extraction at `e5c9846` also made a missing method callable through
`send`. Looking at rescue values alone hid a difference for public-only
operations. CRuby could report a private method in place of an absent
one. Check success, failure and that reason next.

## Thirty-eighth review • 2026-12-13

Seven reflective operations were checked against each command.
Eight lookups started succeeding and six public-only lookups changed
the reported reason for failure. Four unrelated lookups remained
unchanged. [The dispatch proof](../lean/Receiver.lean) shows why equality of
the exception class can hide the second kind of change. CRuby also
checked the target and invoked each returned method.

Only literal names were covered. At `7654c3c`, assigning the name to a
local before the send exposed the same behavior change. An unconditional
overwrite removed it, while a conditional one retained it on one path.
Check the evidence available at the local read next.

## Thirty-ninth review • 2026-12-13

The local read determines which assignment matters. A later unconditional
write rules out a previous value, while a guard can leave it reachable.
[The proof](../lean/LocalDispatch.lean) characterizes all origins under independent
branch choices and connects a preserved verdict to every dispatch.
The two commands preserved four edits, refused six changed lookups
and separately refused four unresolved inputs. TracePoint recorded
56 local values per version across the fixtures.

The planner can establish simple immutable assignments. Copying the
local still causes an unresolved-name refusal, even if a later write
only changes the original variable. Trace the saved value at the copy
site next. Keep mutation outside the immutable assignment model.

## Fortieth review • 2026-12-13

A copied symbol keeps the value at the copy site. The planner now
traces the source from that position. [The proof](../lean/LocalDispatch.lean)
compares this backward trace with forward execution of an arbitrary
sequence of direct copies and immutable writes. A later overwrite can
change the source without changing the saved value.

Across both commands, eight edits preserved behavior, ten changed
lookups and six remained unresolved. TracePoint supplied 136 local
values per version. Mutable strings and conditional copies are still
unresolved in the planner. Before adding more syntax, measure where
the current analysis applies in real code.

## Forty-first review • 2026-12-13

[The read-only survey](../rename/reflection_survey.rb) scanned 385 Ruby files
in tydy at `57aed99`, RBS 4.3.0 and Steep 2.1.0. It found 96 calls
with a first argument. All 38 calls to `respond_to?` used the default
visibility. Among 58 remaining candidates, 37 had a literal name,
13 had unresolved locals and eight computed a name another way.
No calls gained evidence from the local-copy fragment in this sample.
A resolved name alone says nothing about the receiver or whether the
standard reflection method runs.

At `lib/rbs/cli.rb:151` a finite command list selects one of 16
`run_` methods. The same class has a two-argument `run_prototype_file`
with a different contract. Check the prepared argument values against
each selected signature next. This can expose a change that preserves
both the existence of a method and its positional arity.

## Forty-second review • 2026-12-13

The RBS 4.3.0 CLI has 16 command names and 17 methods prefixed with `run_`
with two positional arguments. [The proof](../lean/CliDispatch.lean) checks
each supplied argument domain against every selected contract.
The real inventory passed. Adding a command for `run_prototype_file`,
swapping arguments and overwriting the options value passed arity
but failed type acceptance. A missing target, a changed arity and
an additional incompatible candidate also failed.

The runtime handler must be covered. The result is about input types
at dispatch and leaves implementation behavior open. The next useful
case has the same method name on two owners. The outer `run_diff`
forwards to a keyword call on `RBS::CLI::Diff`. Inside that class,
`run_diff` takes just one `RBS::Diff`. Check the receiver and the
values across this boundary next.

## Forty-third review • 2026-12-13

The outer `run_diff` binds two keyword values from positional arguments.
The inner `run_diff` takes one diff object. [The route proof](../lean/CliDiff.lean)
checks their owners and signatures, binding values and guarded format.
Reordering independent keyword reads was accepted. Seven altered
routes failed, including an assignment after the guard that selected
a different, still valid handler. Runtime candidate coverage and the
behavior of parsing and constructors remain assumptions.

In a disposable copy, extracting the selector into a local and inlining
it again restored the original bytes. Renaming the selected method
instead left an explicit dynamic dispatch assumption in normal mode.
Use both examples to test independently replayable evidence next.

## Forty-fourth review • 2026-12-13

On the RBS 4.3.0 diff driver at line 57, tydy with Steep extracted
`"run_#{format}"` into `handler` and inlined it with exact byte
recovery. Both edits reported `proof: checked`. [Separate replay](../source/cli_selector.rb)
regenerated both proofs from the Ruby and RBS files.
[The theorem](../lean/CliSelector.lean) covers both guarded formats and equality
of results, exceptions and state. The new local must be unobservable.
Three stale or modified proofs failed comparison. Four changes to the
selector, local read, surrounding file or signature were unsupported.

Renaming the inner `run_diff` to `render_diff` instead was refused
under `--strict`. The ordinary write reported `proof: proven` with
a dynamic dispatch assumption. Checking the actual edited declarations
showed an empty candidate list for `diff` and a surviving candidate for
`markdown`. None of these checks establishes whole-command behavior.

A separate reporting defect remains. Add `lib/rbs/cli.rb` to the
[temporary project](../source/selector_roundtrip.rb) before any edits and run
`tydy rename 'RBS::CLI::Diff#run' dispatch --checker steep --strict --write`
there. With the incomplete signatures, Steep 2.1.0 reports missing
types including `OptionParser`. In `SteepCalls#start_of_location`,
calling `line` on an `RBS::Location` raises before an edit can be
assessed. Keep this reproduction separate from the selector proof.

A second extraction in the same real driver also round-trips.
Moving `TypeName.parse(type_name).absolute!` to its own assignment
at line 49 puts a method call ahead of the `RBS::Diff` constant lookup.
Make the assumption on that lookup explicit in the next proof.

## Forty-fifth review • 2026-12-13

Moving `TypeName.parse(type_name).absolute!` before `RBS::Diff.new`
changes evaluation order. Under pure, total receiver lookup,
[the criterion](../lean/CliConstructor.lean) characterizes agreement for
every constructor. The lookup must yield the same class after a
successful computation. A raising computation needs no such equality.

Both real writes reported `proof: checked` and restored the original
bytes. Independent replay includes the lookup conditions in the proof
and JSON output. Two wrong argument reads and a selector proof from
the other extraction failed. The previous selector proofs regenerated
byte for byte. In CRuby controls an actual constant replacement changed
the selected class. A raising argument skipped an autoload only after
extraction. Neither observation is a claim about RBS at runtime.

The installed `exe/rbs` requires `rbs` before `rbs/cli`. A fresh
process found `RBS::Diff` defined and `RBS::CLI::Diff` waiting on
autoload. Check the two owners, their load events and the qualified
reference separately next. Keep any fact about startup distinct from
stability throughout a call.

## Forty-sixth review • 2026-12-13

In a fresh CRuby process after `require "rbs"` and `require "rbs/cli"`,
`RBS::Diff` was loaded from `lib/rbs/diff.rb:4`. The CLI driver's
autoload at `lib/rbs/cli.rb:11` resolved to `lib/rbs/cli/diff.rb:5`
without changing the payload class. [The startup proof](../lean/CliStartup.lean)
matched the two snapshots to the projected events and qualified
reference. It rejected three changes in the source projection, a
wrong definition owner and a shadowed namespace.

A loaded slot gives a direct read if this snapshot still applies.
The remaining obligation concerns the state after computing the type
name. No startup sample proves that this computation preserves the
class. A preliminary probe found that the CLI parser copied a string
with a singleton method. A prefix check on a fresh string could still
reach a prepended implementation. Compare the observed receiver at
the constructor boundary in the two actual driver versions next.

## Forty-seventh review • 2026-12-13

Six isolated CRuby runs compared the original RBS driver and the
actual `extract-local` output. In each run, the parser received a
distinct String object and the constructor received the parsed
`::Foo`. A singleton hook on the argument did not survive option
parsing. A hook prepended to String changed `RBS::Diff` during
`start_with?`. Only the extracted driver constructed the replacement
class. This deliberately breaks the stability assumption identified
in the forty-fifth review.

[The proof](../lean/CliPrefix.lean) relates receiver agreement to the
all-constructors criterion for models matching the successful
computation and its observed stability. The six runs stop at
constructor entry. They give one counterexample and two controls,
without establishing the result for any other inputs. Three flipped
receivers and a pair from different setups failed consistency checks.

The source comparison and the observation proof currently replay
separately. The child checks each fixture's digest before execution.
For a reviewer given only the files, connect the recordings to the
same source pairs and keep their provenance explicit.

## Forty-eighth review • 2026-12-13

[The evidence reader](../source/verify_prefix.rb) ties all six run records to
the source pair and its regenerated conditional proof. It emits
`verified` for the theorem and `counterexample` for stability in the
prepended run on separate lines. Exit 3 distinguishes this outcome
from stale, missing or invalid evidence. Six invalid reports failed,
including a contradictory record with a matching regenerated proof
that failed Lean checking. The records are trusted observations.
Consistency alone cannot establish their provenance.

The next real example is the `cache` receiver in the indexed
initialization at `lib/rbs/resolver/type_name_resolver.rb:33`. The
current guard refuses this receiver. Before relaxing any check, fix
an existing omission in the same evaluation-order test. In
`str&.include?(probe)`, extracting a raising `probe` changed a nil
return to an exception for a nil receiver. Inlining reversed the
change. Both writes reported `proof: checked`.

## Forty-ninth review • 2026-12-13

Before the fix, extracting a raising call from `str&.include?(probe)`
changed nil to an exception for a nil receiver. Inlining made the
inverse change. A constant with only an RBS declaration also exposed
a skipped lookup. Both commands now check ancestor arguments,
including ordinary calls and parentheses. Six guarded edits were
refused without writes and two receiver edits worked. Sixteen CRuby
comparisons included effects and exceptions on both paths.

[The order theorem](../lean/SafeNavigation.lean) compares the two actual
orders, including moving the computation ahead of the receiver. A
continuation returning both values distinguishes all differences
observable to an arbitrary continuation. The receiver itself still
runs once. The source traversal is tested separately.

A trial restricted to the direct receiver of `cache[context] ||= {}`
allowed the real resolver edit and its inverse. Another control exposed
an existing statement-boundary bug. In `probe.upcase if str`, extracting
`probe` moved the call outside the condition. The write reported
`proof: checked` and changed nil to an exception. Correct modifier
boundaries first, then revisit the receiver exception.

## Fiftieth review • 2026-12-13

With a false entry guard, extracting `probe` from `probe&.upcase`
under each of four modifiers previously wrote a change from a nil
result to an exception. The planner now keeps the outer statement
when traversing the body. All four body extractions and two repeated
predicate extractions were refused. The four ordinary multiline
bodies and two once-evaluated predicates still round-trip.

[The counting proof](../lean/Modifier.lean) covers every finite number of
successful tests in a loop with an independent counter. Hoisting
preserves the count exactly for a single iteration in that example.
The 24 CRuby scenarios distinguish even that case by guard order.
The proof assumes normal predicate and body control with explicit
exceptions. It does not model all Ruby control transfers.

The real resolver now provides a narrow positive case. At line 33
the receiver of `inner = cache[context] ||= {}` must run before
the key, the read and any conditional write. Preserve the surrounding
statement guard when considering just this receiver.

## Fifty-first review • 2026-12-13

RBS 4.3.0 `TypeNameResolver#try_cache` now round-trips through
extracting the receiver of `inner = cache[context] ||= {}`.
[The proof](../lean/IndexReceiver.lean) checks the local key and the
continuation's view of locals. CRuby agreed on a cache hit, miss
and exceptions in receiver evaluation, read, write and yield.
The planner allows the direct receiver in the method's own
statement or a simple local assignment. Seven other positions
were refused in both directions. A block was also refused.

[The survey](../source/index_survey.rb) counted planner acceptance for the
fixed new name `saved_context_cache` in library sources. On this
revision, tydy admitted 8 of 13 sites in 59 files, RBS 4.3.0 admitted
17 of 43 in 111 files and Steep 2.1.0 admitted 5 of 32 in 142 files.
These are planning results. Only the resolver experiment above
ran a real edit on those libraries.

A separate check of an existing allowance explains the block
restriction. Given `chosen = :before`, extracting `:after` from
`entry&.fetch(:after)` inside an iterator into `chosen` changed a
later outer read to `:after` even for a nil entry. The write was
reported as checked. Examine the binding introduced by the actual
assignment before considering any more block cases.

## Fifty-second review • 2026-12-13

A block can write an outer local even when that name never appeared
in the block. In four cases the old planner reported a checked edit
and changed a later read from `:before` to `:after`. The new planner
parses both edits together, checking each token's name, position
and depth. The block, lambda, two-level capture and enclosing
block-local cases now refuse without changes. A later declaration
alone leaves the new binding local. Three safe edits worked.

[The binding proof](../lean/BlockLocal.lean) characterizes preservation for
all initial values under the supplied depth interpretation. The
existing freshness check also refused a name explicitly reserved
by the block. Fourteen CRuby comparisons confirmed the captured
writes and controls with and without a skipped argument.

The RBS validator uses `decl.decl.location&.aref(:type_params)`
at lines 238 and 299. A fresh temporary alone does not justify
crossing the earlier calls. Test separately whether a plain symbol
literal can be prepared first without changing effects, exceptions
or the value observed at the eventual use.

## Fifty-third review • 2026-12-13

The RBS 4.3.0 validator now round-trips `:type_params` at lines
238 and 299. [The proof](../lean/EarlySymbol.lean) combines pure symbol
preparation with the fresh binding check. It leaves preceding calls
and receiver evaluation in place. Twelve pairs of CRuby observations
captured the location key, argument identity, call order and three
exception paths in each method. A nil receiver and an absent location
both passed nil to the validator through different paths.

[The planner survey](../calls/symbol_survey.rb) used `component` as the new
name. Of 32 safe-send argument sites with an ordinary symbol, the
new rule gained 11 of 13 in tydy, 5 of 8 in RBS and 3 of 11 in
Steep 2.1.0. No site lost planner acceptance. Only the two RBS sites
above were checked through full library edits in this experiment.

The extraction at line 299 also passed independent proof generation
and replay using an RBS 4.2.0 verification environment. That check
pinned the original RBS 4.3.0 file digest without loading the newer
validator. It provides a second check of the edit, separate from the
CRuby observations above.

Steep's signature validator uses a similar call at line 674.
For a missing namespace, selecting `:keyword` or `:eq` instead of
`:name` preserved the diagnostic code and message but highlighted a
different source range. Follow the actual argument through to the
diagnostic next.

## Fifty-fourth review • 2026-12-13

At Steep 2.1.0's validator line 674, extraction and inlining of
`:name` restored every byte. The released gem lacks Steep's own
signatures. The CLI's successful check on a one-file project
cannot establish all the receiver types here. We used the pinned
validator with real RBS declarations to observe what reaches the
diagnostic.

[The observation check](../lean/DiagnosticRange.lean) derives token spans
from the alias text in Unicode scalar values. Both layouts produced
the expected file, error code, header and name span before and after
extraction. Four changes to the selected component across those
layouts preserved the error code and header while selecting the
keyword or equals sign.

Preserving Steep's internal position can still leave an editor
highlighting the wrong text. A same-line annotation containing a
supplementary character made the formatter's column differ from the
UTF-16 column. This needs a separate check of the protocol default,
server response and unit conversion.

The more immediate problem is an edit that mixes those scalar
positions with UTF-8 byte offsets. With a Japanese comment before
`class Tea`, inlining `NUM` deleted an adjacent `KEEP` declaration
from the signature. The CLI reported a checked write. Fix this
data loss in the shared constant removal path first.

## Fifty-fifth review • 2026-12-13

Both `inline-constant` and `move-constant` could erase an adjacent
`KEEP: Integer` when removing `NUM: Integer` after a Japanese or
supplementary character in a comment. The checked write succeeded
because nothing in Ruby used `KEEP`. The common removal code now
converts the RBS coordinates through `Source#offset`. Moving uses
the same conversion at the destination. A second declaration on
either side on the same line now blocks whole-line removal.

[The splice proof](../lean/SignatureBytes.lean) shows what bytes survive
for supplied boundaries. Six complete files agreed with the CLI
edits. The previous calculation lost the neighbor in four of
them. Line selection remains a separate responsibility. For
example, an annotation on the line before a removed constant can
be left on the next member even in an ASCII file.

The next priority is another checked write. With a Japanese
comment above a class, `encapsulate` inserts the new private reader
between `%a{ticket}` and the method it described. RBS now attaches
that annotation to the reader. Compare the annotation owner in
the actual parsed output, then return to the separate constant
annotation case.

Further position checks include `DeleteClass#own_decls`, which
uses character positions in byte checks. A shared signature
starting with `# 日本日本日本日本` made `delete-class Gone` refuse
its own declaration as a reference. No file changed. A long
Japanese prefix also made `extract-constant` propose a declaration
in the wrong scope and roll the edit back.

## Fifty-sixth review • 2026-12-13

The RBS parser attached `%a{ticket}` to the new private reader
when a multibyte comment shifted the insertion in `encapsulate`.
A class `end` on the same line as the last method caused the
same error with ASCII alone. The old planner also assigned
unattached trailing comments to the reader. All three edits
passed type checking.

The planner now converts the actual closing keyword's coordinates
through `Source#offset`, refuses a shared line and inserts before
trailing comments. An initial backward scan could enter a
multiline RBS literal ending with a line like `# last"`. The CLI
rolled that edit back. Limiting the scan to lines after the last
member kept the parsed string value intact.

[The ownership proof](../lean/ReaderMetadata.lean) checks ordered
metadata for each name. Three full edits retained
the original RBS associations. Six misplacements failed the
independent check.

Deletion also changes which member follows an annotation. For
`Tea::NUM` with a comment and two annotations, both inlining and
moving the constant transferred all three strings to the following
method. The moved constant arrived without metadata. Use the RBS
node locations to determine what should travel with it.

## Fifty-seventh review • 2026-12-13

`inline-constant` and `move-constant` now cut the comment and
annotations attached by RBS to the constant. A move copies the
original text in order. Intervening text, such as an unattached
comment, prevents the edit. RBS removal no longer scans preceding
lines for comments, which protected the last line of another
declaration's multiline string.

[The metadata comparison](../lean/ConstantMetadata.lean) reuses the reader
model's projection by name. Four actual edits retained the metadata
of every unaffected declaration. All four transfers to a following
method and both reversals of annotation order failed the check.

The same issue occurs at class scope. Deleting `Gone` from a shared
signature with `# Doc` and `%a{gone}` attached to it transferred
both to `Kept` in a checked write. A multibyte prefix can also make
the planner see the class's own declaration as a reference. Reuse
the deletion check and share the conversion from RBS coordinates to
byte intervals. Steep's language server reports another set of
positions to editors. Its UTF-16 client contract stays separate.

### Follow-up on constant types

Moving `Tea::NUM` into `Jam` reported a checked write even when
removing the root qualifier made `::Exception` resolve to
`::Jam::Exception`. The same rewrite changed the string literal
type `"::Tea"`. Tests now resolve the emitted RBS and replay both
mutations in Lean. The planner prints the original resolved type.
It refuses relative names that the original environment could not
resolve. A separate fixture left `#: Integer | Exception` on
the moved Ruby assignment. Steep saw the changed annotation and
rolled back. Scarp accepted the write, and running rbs-inline again
generated a type referring to `Jam::Exception`. The next inline-RBS
check must regenerate the signature before comparing resolved types.

## Fifty-eighth review • 2026-12-13

A checked deletion transferred `%a{gone}` and its comment to
`Kept`. A Japanese prefix instead made the planner mistake the
deleted class's own declaration for an external reference. The
constant and class planners now share the conversion from an RBS
environment declaration and its attached metadata to a contiguous
byte range. The reference scan parses binary strings and already
reports byte positions.

Two openings of the class could both remove the same intervening
blank line. Deleting it twice took the first byte from `## Keep`.
[The proof](../lean/DeleteClass.lean) explains the extra cut and shows why
merging the intervals keeps the surviving suffix. Four actual
edits retained every remaining class's metadata and exact bytes.
A reference from another class, a shared line and an unattached
comment inside the metadata all blocked the deletion.

A related insertion problem is visible with `class Tea %a{ticket}`
followed by a method. A new constant inserted after the first line
takes the annotation from that method. Check where a class or
module header ends and how RBS attaches metadata on each side.

A separate lookup risk remains after deletion. With `use Lib::*`
and two declarations `Lib::Gone` and `::Gone`, deleting the former
left the written return type of `Kept#value` as `Gone?`. RBS
resolved it to `::Gone?` instead of `::Lib::Gone?`. Returning nil
kept both versions type correct. Compare resolved names in a
separate experiment after the header work.

## Fifty-ninth review • 2026-12-13

The last line of an RBS header matters twice. A superclass,
type parameter list or module self type can extend past the line
where the class name occurs. A member annotation on the last
header line can already belong to the next member. Inserting a
constant there changed the method's metadata even though Steep
accepted the edit.

[The header experiment](../constants/constant_header.rb) reuses the existing
metadata checks. With complete header locations and character
columns converted to bytes, four real edits kept both the full
expected text and the associations reported by RBS. Two shared
lines were refused. Their hypothetical edits gave the new
constant an existing method's annotation.

A textually preserved type can still change its meaning through
`use Lib::*`. Check this next when deleting a class. A second case
for the same lookup comparison is literal extraction. Under
`Tea::Integer`, writing `NUM: Integer` can describe the wrong
type. With an untyped method result Scarp 0.1.0 accepted this
edit while Steep 2.1.0 rolled it back.

### Follow-up on regenerated constant types

The original Ruby `#: Integer | Exception` referred to the root
exception type. After moving it to `Jam`, Scarp accepted the edit
but rbs-inline regenerated a different type. Resolving the trailing
annotation in its original Ruby context and writing its qualified
type preserved the declaration through regeneration. The replay
rejects the old relative annotation when it binds to `Jam::Exception`.
A string containing `#:` also received its own generated annotation.
Source annotations that rely on `@rbs use` currently require explicit
type names. Reuse the effective import map from the class deletion
experiment before accepting those relative names.

## Sixtieth review • 2026-12-13

`delete-class Lib::Gone` previously passed the checker when a
wildcard started selecting another class. A method returning nil
type checked on both sides. [The new experiment](../signatures/import_sites.rb)
resolves two sites with RBS independently at each endpoint.
The planner now uses the original source spans with the resolved
names, so even a short namespace alias can refer to the class
from within a declaration that disappears.

Of eight cases, two edits preserved all bindings. Three rejected
deletions would have changed a binding. The remaining three would
have left a missing explicit import with identical observed site
names, including a clause shadowed by another import. The
[proof](../lean/ImportSites.lean) separates target existence, effective
bindings and explicit imports. It assumes that the extractor
supplies all relevant sites. The experiment covers two methods,
one of them with an optional type parameter bound.

The class rename command still reported `proven` on two related
edits. Under `use Lib::*`, renaming `Lib::Gone` to `Lib::New` can
let `Gone?` fall back to the root class. A wildcard after
`use Lib::Other as New` can instead capture `New?`. Check both
directions next by comparing actual resolution against the
intended rename at every represented site.

### Follow-up on extracted literal types

`extract-constant` now qualifies the four built-in type names in
both emitted declarations and inline annotations. The replay compares
each resolved RBS type with the class of the value observed in CRuby.
All four shortened names select a nested class in the counterexamples.
The Ruby regression test also regenerates the signatures with
rbs-inline before comparing the resulting types. For future
expansions, include both the resolved output and the Ruby value
whenever a new literal kind is admitted.

## Sixty-first review • 2026-12-13

[Renaming the class](../rename/rename_sites.rb) showed why looking only for
its current name misses changes. `use Lib::*` loses `Gone` and
simultaneously gains `New`. That second event can redirect a
reference to an unrelated alias. Reversing the order of the
imports prevented this redirection.

The planner now resolves the original names and tests which clause
wins for the new name. Seven writes matched the intended bindings
and the unrelated method stayed unchanged. One explicit import
blocked the write. Editing only the declarations would have passed
the same [comparison](../lean/RenameSites.lean) in just two of eight
cases. These tests cover the extracted return sites. The general
proof requires the extractor to supply the relevant sites.

One omitted position is already known. Without any `use`, a
method with `[X < Lib::Gone] () -> X?` retained that bound
after deletion and rename. A nil body let the commands report
`checked` and `proven`, respectively. The absolute form behaved
the same way. Next, decouple traversal of type parameter bounds
from the presence of imports, and verify resolution in the
original lexical context.

## Sixty-second review • 2026-12-13

`RBS::MethodType#each_type` skips the type parameters. Traversing
their bounds only for files with imports let a method lose its
constraint on a class after a successful deletion or rename.
Scanning the parameters at their declaration now keeps the
original lexical scope. The same walk checks a module's self
types, including their arguments, inside the module.

[Ten projects](../signatures/parameter_sites.rb) included a bound on an
array element, a class default type, a wildcard affecting
`_HasValue[Gone]` and a self type naming the module's own
`Gone`. All ten renames preserved the intended bindings and eight
deletions were refused. The [comparison](../lean/ParameterSites.lean)
detected ten missing or spurious edits and ten changes of role.
Its scope is the extracted list of named types with at most one
argument at each level. A separate CLI check also updated a union
and an optional upper bound. A singleton self type exposed an
upstream Steep 2.1.0 ancestor validation error and is outside
this experiment.

The next gap is on the declaration side. With a separate
`class Lib::Gone::A = Object`, both checkers allowed a rename to
retain the old namespace on the left of the alias. Test this
independently from renaming the class on its right.

## Sixty-third review • 2026-12-13

The alias `class Lib::Gone::A = Object` could outlive its owner
after a class rename reported `proven`. The planner now checks
the declaration path separately from the referenced type, including
the paths of constants, interfaces and type aliases. Counting
components from the original location matters because RBS can
expand a relative name to a longer absolute name during resolution.

[Eight renames](../signatures/declaration_owner.rb) preserved the actual alias
paths and targets. The independent [check](../lean/DeclarationOwner.lean)
detected sixteen changes to just one side. An absolute alias
declared inside another class and a relative declaration under
`use Lib::*` tested the distinction between source spelling
and effective owner.

A new name can also capture a reference to an existing alias.
With `class New = Object`, a nil method in `Lib::Kept` declared
with return type `New?` changed from `::Object?` to `::Lib::New?`
when `Lib::Gone` was renamed to `Lib::New`. Steep and Scarp both
allowed the write. The absolute spelling and the same relative
name outside `Lib` continued to refer to `::Object`. Next compare
the declaration selected by the written name and its normalized
target, retaining those two unaffected cases.

### Follow-up on inline annotation ranges

A checked class rename changed `"open #: Old"` and heredoc text
that looked like inline annotations. Even an edit confined to
a real comment could change `"label Old" | Old` to
`"label New" | New` in regenerated RBS. The planner now reads
Prism comment spans and limits rename candidates to RBS name
tokens. A replay checks the emitted ranges and two observed Ruby
strings, and the regression regenerates the signature containing
the quoted string and symbol. The checker for byte containment
can be reused when additional inline annotation forms are parsed.

A record label can still look like a class name to the lexer.
In `@rbs return: ({ Old: Integer } | Old)?`, renaming the class
to `New` also rewrote the `Old:` key in regenerated RBS. Use
parsed type-name locations to preserve record keys and other
annotation roles that share the same token kind.

The planner now projects name spans from parsed inline types.
Renaming a class updates the type in `({ Old: Integer } | Old)?`
and the owner in `Old::Tag`. The key `Old:` is preserved when
the signature is regenerated. Deletion also accepts a file where
the same spelling occurs as a key and a bound method variable.
The replay checks these byte ranges using the existing containment
theorem. The next pass on inline annotations can reuse the parsed
type positions for type-alias bounds and method-level constraints.

An inline `use` changes how the parsed name resolves. With
`# @rbs use Lib::*` and `# @rbs return: Old?`, rbs-inline emitted
`::Lib::Old?` after name resolution. Renaming the class updated
the generated file to `::Lib::New?` and returned `proven`.
Regeneration then resolved the untouched Ruby annotation to
`::Old?`. The next experiment should compare the effective
imports of the Ruby file and verify the regenerated signature.

## Sixty-fourth review • 2026-12-13

Adding `Lib::New` can redirect `New?` inside `module Lib` even
when the original alias lives at the root. Qualifying it as
`::New?` keeps the alias. The shorter nesting of `class Lib::Kept`
does not search `Lib`, and the same edit there is unnecessary.

[The six comparisons](../signatures/alias_capture.rb) preserved the original
alias and the intended normalized target. Three needed a
qualification. With `class New = Lib::Gone`, undoing just that
qualification gave the same final type while bypassing the alias.
[The proof](../lean/AliasCapture.lean) distinguishes these outcomes.
An alias at the exact destination blocks a rename. A deletion
does not introduce a new name, so the placeholder used by the
planner must not trigger such a check.

The next failure happens earlier, when parsing a type parameter.
A method `[New] () -> Gone?` and a method in `class Kept[New]`
both acquired a variable in their result after a rename that
Steep and Scarp allowed. DefinitionBuilder reported
`RBS::Types::Variable` instead of the intended class instance.
An absolute path prevented this capture. Check the actual kind
and scope of each use next.

A separate `inline-type tea` case also leaves a reference behind.
With `type tea = String`, `type cup[X > tea] = X` and a method
returning `tea?`, the Steep-backed command removed the alias while
the lower bound still named it. An upper bound in a Ruby method
annotation also survived. Revisit the alias scanner after checking
the type parameter scopes. Check both actual type references and
unchanged record keys.

## Sixty-fifth review • 2026-12-13

A method sees the parameters of its own overload. An instance
method also sees the enclosing class's parameters, while a
singleton method can have parameters of its own. A single
replacement spelling for the full method can therefore be wrong.

[Eight renames](../signatures/type_variable.rb) preserved ten references to
the class and one existing variable. Using the bare name
everywhere would have turned six references into method variables
and one into an owner variable. The [proof](../lean/TypeVariable.lean)
identifies precisely the scopes requiring qualification under
the stated lookup assumption. The CLI tests also cover the
bound of another parameter.

The next issue occurs when removing a type alias. With matching
handwritten RBS and Ruby annotations for `[X < tea] () -> X?`,
`inline-type tea` replaced the bound only in the handwritten
signature. Running rbs-inline again produced a reference to
the missing alias. Compare parsed type positions across both
sources and verify the regenerated output. Track record keys in
class rename annotations as a separate follow-up.

The `inline-type` command uses Steep for both checks regardless
of `--checker`. In separate `check --severity-level=hint` runs,
Steep 2.1.0 and Scarp 0.1.0 both accepted the original, the
dangling lower bound and the correctly expanded lower bound.
Use direct inspection of the bound to distinguish those results.

## Sixty-sixth review • 2026-12-13

The locator skipped type parameters of an alias declaration.
The method type iterator skipped bounds in a Ruby annotation.
Both left text behind when removing `Lib::tea`. With a root
`tea` alias for Integer, a missed reference silently changed
from String to Integer. A check for dangling names alone would
accept both results.

[Four edits](../signatures/inline_bound.rb) now use resolved alias nodes
and parse the type in a single-line Ruby comment. Each run compared the
other alias's parameter, a handwritten method and the same
method regenerated in a separate environment. Restoring the
old partial edit changed two of those three sites every time.
[The proof](../lean/InlineBound.lean) preserves every observed position
under a stable interpretation for the other names. It relies on
RBS resolution and on the Ruby traversal finding each position.

An inline `# @rbs use Lib::*` can redirect an apparently bare
`tea` to the imported alias. Expanding the root alias using only
lexical scope would rewrite the generated method to Integer.
The command requests an absolute name in that case. A qualified
reference, a record key and literal values survived unchanged.

One further case remains. Splitting `#: [X <` and
`#   tea] () -> X?` across lines left the second line unchanged.
After regeneration the bound went from String to Integer. Check
continuation lines separately from the next experiment.

Next, compare a signature generated by RBS itself. For `Pair[A]`
with `initialize: [A, B < A] (A, B) -> void`, the command
`rename-type-param` changed the method parameter to `P` and
reported a checked write. RBS 4.3.0 built `Pair.new` with
`[A, A@1, B < A]` before and `[A, P, B < P]` after. The bound
moved from the first parameter to the second. Check both the
written signature and the constructor by position.

## Sixty-seventh review • 2026-12-13

[Eight proposals](../signatures/constructor_bound.rb) preserved the type
parameter bindings in the selected method. Five changed the
origin of a constructor bound. The difference appeared with
direct upper and lower bounds, an initializer inherited from a
parent with no type parameters, and `alias initialize setup`.
A child can lose a collision with the old name or acquire one
with the new name. An existing unrelated collision and two
bounds inside Array remained stable.

The product numbers the parameters in each built overload. It
compares the generated constructors of classes with an overlapping
old or new parameter, including the result after writing. A test
also changes a child between planning and comparison. This
measures a difference in the loaded environment. It leaves
existing constructor issues untouched.

[The proof](../lean/ConstructorBound.lean) compares a single reference
under a fixed bound direction and nesting depth. Two different
parameter slots can be distinguished by String and Integer,
even though the builder can invent fresh names on each run.
The argument assumes the compared slots differ from the
constrained one. This result concerns the generated contract.
It does not predict which calls a particular checker diagnoses.

Next, address the split method bound from the previous review.
Keep the original comment markers and line endings, verify the
actual file after editing, and check rbs-inline's regenerated
bound in a separate RBS environment.

### Regenerating inline signatures after a class rename

The reproduction from the sixty-third review is covered by
[three generated examples](../rename/rename_sites.rb). The class planner now
reads `@rbs use` in source order and qualifies references to the
renamed class. The wildcard case kept `::Lib::New` after rbs-inline
regenerated the file. Keeping the original annotation selected
`::Gone` instead. A namespace alias and an import shadowed by a
later clause provide two further controls. Lean compares resolved
reference sites. The comparison relies on rbs-inline and the RBS
resolver for the extraction of those sites.

Share byte-preserving comment grouping with the alias-bound work.
Then use the same regeneration check for a relative annotation
on a moved constant. Direct imports of the target currently block
the class rename and should be covered before allowing edits to
those directives.

## Sixty-eighth review • 2026-12-13

A split bound previously survived a checked write because its
second comment had no type marker of its own. Regeneration
resolved it to the root alias instead of the removed local alias.

[Three real edits](../source/continuation.rb) now share the class planner's
grouping of comments. They cover a bound, a return type continued
across an empty comment and a record with CRLF and a multibyte
literal. In all three cases rbs-inline regenerated String. Using
the old comments with the new declarations selected the root
alias for Integer every time.

[The byte proof](../lean/Continuation.lean) combines the existing splice
theorem with an arbitrary number of equal-width substitutions of
spaces for continuation hashes. It preserves the entire Ruby
file around the selected type. It assumes that the extracted
token occupies a single line. Tests cover differing comment
columns, indentation, blank lines and a malformed continuation
that must leave both files untouched.

The next opportunity is a refusal. A bare `tea` under
`# @rbs use Lib::*` can name `Lib::tea` while a root alias
has the same name. Reuse the ordered import map and compare
real generated signatures. A direct import of a removed alias
would itself need an edit. Keep that case separate, and check
whether Steep and rbs-inline read each annotation in the same
context before accepting an expansion.

### Moving a constant across inline imports

A trailing type assertion can use both file imports and a
continuation line. The move now resolves the complete annotation
at the origin and replaces it with one qualified assertion at the
destination. The rbs-inline replay starts with `Numeric | Comparable`.
Keeping the short names at the destination produces `Symbol | Range`.
The shared import parser also serves class renames. The move refuses
to carry a file-wide import attached directly to the assignment.

Steep can resolve a trailing assertion differently from the separate
rbs-inline generator. With an alias unknown to Steep, a diagnostic
disappeared after the move and the existing write check rolled it back.
Keep this check and compare both interpretations before extending the
coverage of trailing annotations. For `inline-type`, start with
declaration annotations whose regenerated type references can be
checked independently.

## Sixty-ninth review • 2026-12-13

Five [real alias expansions](../signatures/inline_imports.rb) kept the meaning
of a handwritten method, an independently generated method and
a second alias. Reversing overlapping imports selected a different
alias. Restoring the original Ruby annotation after deleting the
local alias produced Integer in one case and Symbol in another,
where both should have produced String.

The [proof](../lean/InlineImports.lean) combines the existing site
comparison with expansion. If every other name retains its
meaning and the replacement denotes the removed alias, each
observed site keeps its meaning. A removed name cannot remain in
the direct imports, even in an earlier clause masked by a later
one. Tests include a direct import through a module alias.

The Ruby planner shares the import table with class renames and
constant moves. A leading method type or `@rbs` declaration in an
enabled file can use that table. A trailing assertion or a Steep
variable annotation may have another interpretation and still
requires qualification.

Steep's explicit type arguments need separate coverage. For
`def pick: [A] () -> nil`, both versions of `pick() # $ tea`
return nil. The command reported a checked write, yet observing
`Steep::AST::Node::TypeApplication#types` revealed a change from
`::Lib::tea` to `::tea`. The former denoted String and the latter
Integer. Check argument positions and resolved types next.

### Retargeting direct class imports

The class rename keeps the short name of a direct import, including
when that name was implicit. It updates a target written through
a namespace alias. The [replay](../rename/rename_sites.rb) compares the
edited and regenerated signatures and checks the target selected
by every direct import key in three handwritten examples. A later
clause can shadow the retargeted import, so keeping its position is
as important as keeping its key.

Wildcard imports of a renamed namespace and a direct import using
the new name as its local alias remain refused. Their lookup can
interact with other clauses that export the same name. A next
experiment should check the full effective map in those cases,
including nested type and namespace references.

A class rename also needs to cover Steep's explicit type arguments.
`pick() # $ Old` resolved to `::Lib::Old` originally and to the root
`::Old` after renaming `Lib::Old`. The method returned nil in both
cases, and the current checker reported a proven write. Compare
the parsed type arguments and their bindings in class edits using
the same parser as the alias-expansion follow-up.

## Seventieth review • 2026-12-13

The [Steep observation](../signatures/type_applications.rb) exposed a second
failure mode in addition to the stale alias. For
`pick() # $ (::String), ::tea`, Steep 2.1.0 reads one argument.
The location of the first type ends before the closing parenthesis,
so Steep finds no comma. The unparenthesized first argument
preserves both positions.

[Three edits](../signatures/type_arguments.rb) kept all six explicit arguments
under their intended interpretations. A stale Ruby file changed
one or both argument meanings in every case. The [proof](../lean/TypeArguments.lean)
also rejects the one-argument observation. It assumes stable
interpretations of other names, and handles nested Array and
optional types. It does not establish that a type argument meets
its bound or that a checker chooses a particular overload.

The shared parser requires a complete list, using the same RBS
type boundaries as Steep. The editor keeps parentheses around
nested replacements and checks the new list's length. An alias
rename that would leave a reference in a type comment now stops.
The Ruby tests include an inline wildcard that Steep does not
apply to the explicit arguments, and check a union, a record
key, a symbol, a non-ASCII string and incomplete lists.

Next, use the same parser and observation for class renames
and deletions. After that, revisit the refusal to expand aliases
in handwritten RBS with imports. A wildcard can leave enough
information in the resolved type tree while a direct import
could still point to a removed declaration.

## Seventy-first review

A rename now finds the class inside an explicit Steep type
argument without requiring rbs-inline to be enabled. [The replay](../signatures/class_type_arguments.rb)
compares a nested reference and a separate argument naming the
root class. The latter is unchanged, and the former follows the
renamed class. The same site blocks a deletion. A detached
comment stays untouched.

The replay observes arguments from Steep. Ruby source traversal
identifies the selector line and lexical namespace. The current
projection checks every position in the observed list, including
the argument that did not change. Next, compare the meaning of
alias references in handwritten signatures with imports and
require a regenerated or independently resolved control for every
widened case.

## Seventy-second review • 2026-12-13

The import check used to reject a file containing an unrelated
`use` directive. Handwritten references now follow the names in
the resolved RBS tree. Every explicit import is checked separately,
including one hidden by a later clause or spelled through a module
alias. A direct reference to the deleted alias still stops the
command. Files that disable name resolution are outside this change.

[The paired replay](../signatures/inline_imports.rb) passes ten real writes and
two refusals. Restoring both consumers can make them agree again
while silently changing the alias to Integer or Symbol. The
[agreement theorem](../lean/InlineImports.lean) derives agreement from
the stronger check of each site's relation to the original.

[The real parser](../signatures/inline_parser.rb) had one such unrelated import.
In an isolated copy of RBS 4.3.0, the command removed
`RBS::InlineParser::Parser::module_context` and replaced six references.
Rebuilding the signatures found ClassDecl and ModuleDecl at each of
the six positions. The [union proof](../lean/AliasUnion.lean) allows any
fixed predicate on the branch names, holding the surrounding type
constructors fixed. Removing ModuleDecl at one return position fails
the proof check and adds a Steep method body mismatch. The partial
project includes only one Ruby file. Its nine existing missing-method
diagnostics and 381 calls were unchanged by the actual command.

The second union in the same signature, `Diagnostic::t`, has
thirteen branches spread across eight lines. The command refuses
it as if another declaration shared the line. Next test whether
the exact declaration span can be deleted with its line endings
while preserving every other declaration and attached comment.

### Binding an explicit type argument at its selector

Steep attaches `# $ tea` on the line of `pick()` even if the
comment follows the closing `end` of the namespace. Looking up
the type at the comment would see the root alias. In the
[replay](../signatures/type_argument_context.rb), the original checked
argument is `::Lib::tea` and leaving the comment unchanged
after expansion resolves it to `::tea`. Tydy uses the selector
location instead and writes `::String`. The existing positional
proof verifies this observed edit and rejects the stale one.

Class edits and alias expansion now share selector collection.
Detached comments stay untouched. When candidates on a line disagree on whether a name denotes the alias, the planner asks for separate lines.
The comparison uses Steep 2.1.0 to observe the selected argument.
It projects one resolved type per argument.

## Seventy-third review • 2026-12-13

`inline-type` removed the complete eight-line declaration for
`RBS::InlineParser::Diagnostic::t` and expanded its thirteen
members in both `Result#diagnostics` and `Parser#diagnostics`.
A token check keeps an embedded comment from disappearing. A hash
mark within a literal is safe. The Ruby examples also exercise
both shared line boundaries, CRLF, non-ASCII text and a comment
belonging to a following method.

[The replay](../signatures/inline_parser.rb) checks the union at each Array
element and replays the earlier `module_context` case. Omitting
`ClassModuleAliasDeclarationMissingTypeName` at the first reader
left the observed Steep diagnostics unchanged. Parsing
`Choice = object() #: class-alias` produces exactly that diagnostic.
Lean verifies that its class name is accepted by the actual reader
and missing in the mutant. This is a concrete observation of branch
membership. It assumes the meanings of the branch names are stable.

[The byte theorem](../lean/SignatureBytes.lean) handles any finite series
of nonoverlapping replacements. It checks the complete two outputs
against the original files and the supplied edit spans. Changing a
neighboring method result fails that comparison. The spans come from
the pinned signature independently of the CLI's plan. Neither the
RBS parser nor the source location extractor is verified in Lean.

Next, `extract-type sig/inline_parser.rbs:113:56 body_node` targets
the second argument of `visit_class_or_module_body`. It stops at
the superclass header, then an independent guard rejects imports.
A preliminary copy without these restrictions completed the round
trip, with both branch names fully qualified in the final union.
Check insertion and use-site alignment before widening the editor.

### Explicit type arguments in symbol-to-block edits

A comment on the line of `names.map(` stays attached to `map`.
Collapsing its argument list previously erased it. A comment
after a closing parenthesis on a later line can have no target.
Collapsing that call can make Steep attach the comment for the
first time. [The replay](../signatures/block_type_arguments.rb) observes both
cases, checks their argument lists in Lean, and compares the
results in CRuby. Tydy keeps the parentheses in these cases and
puts the new method call on its own line when needed.

A comment inside the symbol argument or a closing-line comment
that another selector may read still stops the edit. The current
evidence checks the attachment and a concrete Array example.
Keep it separate from the runtime premise that the chosen method
yields exactly one value to the block.

## Seventy-fourth review

The [parser replay](../signatures/inline_parser.rb) extracts
`Prism::ClassNode | Prism::ModuleNode` from
`visit_class_or_module_body`'s second required argument and
inlines the new `body_node` alias. A superclass can continue the
class header, so the editor locates the last header line from the
RBS tree. The editor rejects a header sharing its line with a member.
It renders resolved types in the definition and qualifies the reference
in a file with imports. The preview confirms the reference and its
type before writing. A fresh-name search also checks type comments
and signatures outside the selected file.

The replay compares the union at its exact parameter position and
proves the two edits against the complete file bytes. After the round
trip, both branches remain with explicit root qualification and
parentheses. A mutant without ModuleNode omits a class of AST node
that Prism produces. The comparison assumes stable meanings for the
resolved names and correct RBS extraction of their roles. The Ruby
fixtures cover CRLF, a documented following member and a spelling
reserved by an import or a type argument.

In RBS 4.3.0, the return tuple of `MethodTypeAnnotation.build`
starts at `sig/ast/ruby/members.rbs:64:121` and spans five lines.
The editor still refuses a selected type spanning several lines.
Inspect that example for extraction and inlining. Check every tuple
position, exact surrounding bytes and the disposition of comments.

### Positional yields in symbol-to-block edits

[The send model](../lean/SymbolProc.lean) proves that a symbol proc and
its expanded block prepare the same receiver and positional
arguments exactly when the yield supplies one value. For a list
of such yields, both versions run the same dispatcher in the
same order. The theorem holds for any dispatcher and retains
the state at the first exception.

[The replay](../calls/symbol_proc.rb) runs the real edit on an Array
call. It compares an empty input, two normal sends, and an
exception that prevents a later send. A two-value CRuby
control records the extra argument only through the symbol
proc. The proof assumes the usual `Symbol#to_proc` and a shared
dispatch rule. The command's arity check uses the checked block
signature. Reflective changes to dispatch and keyword yields
remain separate premises to examine.

A separate CRuby control supplies exactly one receiver with a
protected method. Its RBS describes the method as public. The
previous planner would report a checked write. The symbol proc
raises NoMethodError while an explicit receiver in the same
class succeeds. The replay compares the dispatchers in Lean
and exercises the new source guard. The planner checks protected
definitions and visibility directives in the Ruby project before
changing the call. Runtime visibility changes outside the examined
source remain a premise of the send model.

A CRuby control also found that `alias value source` inherits
`source`'s protected visibility even after a bare `public`.
The current guard checks the names in explicit declarations and
visibility directives. Follow alias links before relying on the
same-dispatch premise for calls that reach Ruby method aliases.

## Seventy-fifth review

The [tuple replay](../signatures/annotation_tuple.rb) extracts the five-line
return type of `MethodTypeAnnotation.build` in RBS 4.3.0 and
inlines the resulting alias. All three positions retain their
types, including the union inside the Array and the final union.
The [tuple proof](../lean/AliasTuple.lean) checks acceptance for arbitrary
values and arrays, assuming fixed interpretations for the observed
names. The RBS parser produces a real SyntaxError in the middle
Array and the final position. A mutant omitting it from the Array
fails the check even though the last position still admits it.

Both exact byte checks use [bounded chunks](../lean/SignatureBytes.lean)
from the complete files. Their cut points come from offsets in
the pinned signature independently of the editor's plan. The proof
preserves every byte between and outside the specified spans. CRLF,
non-ASCII literals, trailing documentation and embedded comments
are covered by the Ruby fixtures. The editor refuses an embedded
comment because replacing the type would discard it.

The alias reference and declaration are separable in this example.
Next try renaming `RBS::InlineParser::Parser::module_context` with
the existing handwritten import. Compare the six resolved references.
The current refusal treats any directive as a visibility change.
Check whether a renamed name would capture a wildcard import or
leave a direct use of the old spelling before admitting the edit.

### Protected method aliases in a symbol proc

An alias of a protected method keeps that visibility even if
a later directive makes the source public. The control now
uses both `alias` and `alias_method` in a two-link chain. CRuby
shows that the symbol proc raises NoMethodError while the
expanded block reaches the protected method. The planner finds
the literal alias chain and refuses before writing.

[The proof](../lean/SymbolProc.lean) models the visibility at alias
installation and checks that rewriting the source binding
leaves the alias binding intact. The implementation follows
known spellings across project files and conservatively joins
owners. Computed alias names and runtime changes outside the
source scan remain premises of the same-dispatch argument.

## Seventy-sixth review

The [InlineParser replay](../signatures/inline_parser.rb) renames
`RBS::InlineParser::Parser::module_context` to `parser_context`.
The existing import stays in place. The alias definition and six
references change, with the same resolved union at all six positions.
An alternate file leaves one stale reference and gives that
spelling a root binding. Lean rejects the resulting capture and
compares the actual edit with independently found byte spans.

The rename planner now accepts handwritten files with unrelated
imports when the preview preserves the alias bindings. Tests
cover a wildcard, a namespace alias, a qualified root reference
and wildcard capture in a read-only dependency. Affected external
RBS files are parsed again for the preview. Unchecked signatures,
type comments and generated references still use their existing
guards. A direct import of the old alias or a dangling import
that would start resolving to the new alias still blocks the edit.

Next try a direct import that has its own local key, such as
`use Box::state as saved`. Keep the key and recheck the target
and reference sites. In particular, a later wildcard can override
a direct import even when that import is still present.

### Replacing the symbol converter

A direct `Symbol#to_proc` override can ignore the method chosen
by the symbol. In the new [control](../calls/symbol_proc.rb), Steep
previously checked the block edit even though CRuby changed the
array from `["overridden"]` to `[3]`. The planner examines direct
reopenings of Symbol, literal class evaluation, explicit method
changes, and include or prepend calls that could replace the
converter. The command refuses the observed rewrite.

The replay checks both runtime results in Lean. The singleton
yield theorem retains its premise of the ordinary symbol
converter after argument evaluation. Project code loaded outside
the source scan and indirect metaprogramming remain outside that
check.

## Seventy-seventh review

The [direct alias import replay](../rename/rename_alias_imports.rb) compares
four resolved references before and after a rename. A direct
import keeps its local key, whether written explicitly or supplied
by the old name. Omitting the synthesized key in the control
changes the optional position to a root alias. A later wildcard
keeps winning for the shadowed reference. Lean checks the
ordered direct bindings and separately accepts only the observed
reference mapping.

The owner lookup now follows namespace aliases across the
entire path. A nested import can target an existing alias, or a
spelling that has no declaration yet. A pre-existing import of
the destination blocks a rename even if another clause shadows
it. An unused import outside the writable signatures still
blocks the rename. The final preview compares the resolved
references, including those in read-only dependencies.

The type argument experiments found a different limit in Prism
selector collection. A heredoc can contain a Ruby comment and a
call inside interpolation without producing an attached type
application in Steep. The ordinary quoted version attaches the
same argument. Compare the two and preserve the ignored comment
bytes when rewriting an alias.

## Extracting a local with explicit type arguments

The old extract-local edit moved `pick()` to an assignment and left
`# $ String` on the line that now reads the local. CRuby returned the
same value, but Steep stopped applying `::String` to the call. The edit
now moves the comment with the only selector on the line when the call
is a direct positional argument of an implicit-receiver call in an
ordinary method statement. It refuses when moved selectors share a line
or the surrounding syntax can suppress the type application.

The replay checks a real edit and the old generated shape in CRuby,
then compares their independently observed Steep arguments in Lean.
Next, check whether the inverse inline-local rewrite can prove the
comment still attaches in its new context. Include a declaration
factory, which can suppress an argument's type application.

## Seventy-eighth review

The [interpolation replay](../signatures/type_argument_heredoc.rb) runs two
versions of one program in CRuby. Each returns `"ready\n"`
before and after the type alias is inlined. The heredoc contains
a real Prism comment and a selector inside the interpolation.
Steep's expression range ends on the opener line, so no type
application is attached. In an ordinary quoted interpolation the
same argument resolves to the local alias and expands to `::String`.
Lean checks both observed lists and distinguishes the missing
argument in the quoted control.

The shared selector inventory excludes calls beyond their
interpolation's heredoc opener. The editor leaves the ignored
comment bytes intact. Tests also cover a command heredoc. The
type alias rename keeps its general type-comment refusal. Other
attachment cases remain open. Next compare the special argument ranges of
`Data.define` and `::Data.define` with qualified receivers and
the body of a passed block.

## Seventy-ninth review

The [factory replay](../signatures/type_argument_factory.rb) independently
parses seven programs and observes their resolved explicit type
arguments during checking. Steep skips the interior comment in
multiline ordinary sends to `Data.define`, `::Data.define`, and
`Struct.new`. A qualified spelling, a type application on the
factory selector, or a final assertion makes the interior
argument active. The block case keeps the interior comment and
updates the active comment in the block body.

The alias inlining reads attachment sites from the typing of
each checked file. It groups them by comment line and checks
their coordinates again after writing. A different call can get
the same type with the same number of attached arguments. The
replay compares coordinates and resolved types separately in Lean
and rejects that relocation. CRuby returns equal record members
and contents for each accepted change.

A separate CRLF fixture exposed a coordinate mismatch. Steep parses
with normalized newlines and reads the comment from its original
buffer. Scarp still reads the argument, so the editor refuses when
a relevant comment after CRLF has a possible selector. The refusal
preserves the Ruby and RBS bytes. The mixed-ending control accepts
a comment before the first CRLF.

Files without a Steep typing still use the conservative selector
scan. Next compare available attachment evidence from both checker
backends for rewrites that intentionally move selectors.

## Eightieth review

The old local inlining could turn the detached annotation in
`saved # $ String` into an active argument when `saved` became
`pick()`. It could also insert a multiline value into a call,
leaving the annotation after a closing parenthesis on another
line. Both backends accepted those edits. The [replay](../signatures/inline_type_arguments.rb)
checks the independently observed argument lists and the same
CRuby values and effects in both counterexamples.

The guard refuses edits that can introduce those attachment
changes. An ordinary call with a direct same-line argument
keeps its annotation when the replacement also fits on one
line. Substitution of a single-line literal does not add a
selector. A value with an embedded type argument still needs
evidence that the comment can move with its call.

Next try the inverse of the checked extraction for one positional
argument, including the declaration factory refusal.

## Explicit type arguments in a reopened class through an alias

Steep attached and resolved the comment in `class Names::Kept` under
`Outer` to `::Lib::Kept::tea`. The editor passed the unnormalized
`::Outer::Names::Kept` context to the RBS resolver and raised before
writing. Looking up the qualified path from its surrounding context
preserves the canonical owner. An ordinary bare declaration still names
a child of its enclosing declaration.

The actual edit replaces the reference with `::Symbol` and both Ruby
files return `nil`. The unchanged-comment control resolves elsewhere
after the alias is removed. The Lean replay distinguishes that stale
type argument. Next, compare the resolved arguments on both sides of
a rewrite, in addition to checking the Steep attachment coordinates.

## Eighty-first review

The [round-trip replay](../signatures/extract_type_arguments.rb) uses the CLI
to extract the only selector on an argument line and then inline
the resulting local assignment. Steep still resolves the argument
to `::String` at the same call in all three versions. Lean
checks the independently observed owner, argument value, and
original and restored source bytes.

Inlining carries the argument only back to a direct positional
argument on its own line in the next ordinary method statement.
A declaration factory can suppress that argument, so the command
refuses that control. Parser normalizes CRLF before Steep reads
comment offsets from the original buffer. Scarp can retain an
argument that Steep misses on CRLF. Extraction still tests
byte preservation on CRLF and the inverse leaves those bytes in
place until the attachment can be checked.

Next compare the inner and outer attachment sites when both calls
have explicit type arguments on separate lines.

## Eighty-second review

The [paired replay](../signatures/local_type_argument_pairs.rb) checks an
ordinary two-call round trip. The outer `use` reads
`::Symbol` and the inner `pick` reads `::String`. Extraction
changes the source order of the call sites. Inlining restores the
original bytes. The moved-comment and swapped-type controls change
these associations and preserve the CRuby return value and trace.

The replay checks one unique Prism call of each name in every
version. It resolves arguments in the active Steep method-type
check and verifies the application sites independently in the
parser. The JSON records contain both sites. A missing explicit
application is represented as `null`, and incomplete observation
fails before emitting a comparison. The shared comparison can
preserve reordered rows while detecting both wrong associations.

Next try a fixture with two calls of the same name. It will need
an independently validated role or a conservative refusal when
the call sites cannot be paired.

## Eighty-third review

The [same-name replay](../signatures/same_name_type_arguments.rb) compares
`pick(:outer)` with `pick(:inner)`. Extraction changes their
source order, inlining restores the bytes, and the type arguments
stay with their original roles. The collapsed and exchanged
controls still change the type arguments. The replay rejects
using the same literal role for both calls.

The duplicate-spelling example uses two `pick(:same)` calls and
checks their roles separately from the type arguments. One call
is copied from a positional argument to the generated assignment.
The later call stays in the unchanged part of the source.
The replay reconstructs the actual edited bytes with two verified
replacements. It exposes each role's measured byte interval for
independent checking of the unchanged selector across both edits.
A multibyte comment before the calls distinguishes the byte
positions from character positions.

Next measure attachment and inferred values for a trailing
type assertion, using separate observations of the initial
expression, the resulting local read and the outer call.

## Extracting a directly asserted expression

Steep inferred `Array[String | Integer]` for an asserted
array argument. After the old extraction, the assertion attached
to the local read and the moved array narrowed to `Array[Integer]`.
The call type, diagnostics, and Ruby value all stayed the same.

The checked edit carries the assertion to the right side of the
new assignment for a single-line array or call used as a direct
argument in an ordinary method. The independent replay checks
both the assertion target and the array's inferred type in Lean.
An enclosing call or a preceding CRLF would need a separate
attachment check, so the editor leaves those cases in place.

Next test the inverse edit and independently check whether an
assertion applies to the selected expression in enclosing syntax.

## Local edits that can change a source line

The [line replay](../locals/line_sensitive_local.rb) observes three cases
in CRuby. Moving `__LINE__` or the call to a stack observer shifts
the reported line. Deleting an assignment shifts a later
`__LINE__`. All three accepted-source versions keep the original
bytes because the command refuses the changed line observation.

The guard reads the whole Prism tree of the edited file, including
the receiver of a singleton class. An earlier `__LINE__` control
can still be edited after that observation. It checks explicit
stack queries in project Ruby files, including a callee in a
separate file. Dependencies outside the project inventory and
dynamic dispatch remain assumptions for stronger runtime claims.

Next compare the inverse inline edit for a carried type assertion.
Keep the type and attachment observations distinct from the
runtime line check.

## Inlining a local with a trailing type assertion

The [assertion replay](../signatures/extract_type_assertion.rb) now inlines the
generated assignment and recovers the original Ruby bytes. The
assertion stays on the array expression and Steep infers the
same widened array type at every stage.

When an existing assertion belongs to the local read, replacing
that read can move the hint to the value expression. A separate
CRLF control starts with a detached assertion and would attach
it to an integer after removing the first line. The command
refuses both cases. An assertion on an unchanged outer call
remains possible.

## Observing shifted declarations

A local extraction moved an unrelated method declaration's
`source_location`. Inlining moved a later constant's
`const_source_location`. The replay observes each declaration
line in CRuby, checks its source bytes in Lean and confirms the
command refuses the candidate. The observer check recognizes
these explicit calls across project files.

Next match each untouched `__LINE__` to its corresponding
offset after the edit. Two line changes can cancel at one
observation and still change another between them.

## Transporting each source-line observation

The [line transport replay](../locals/local_line_transport.rb) checks two
inlinings. Removing the two-line assignment and copying its
frozen string twice keeps the total number of lines in both
cases. Inlining is allowed when the lines at all surviving
`__LINE__` tokens agree. A token between the two reads still
moves, so the corresponding control is refused.

The editor follows the unchanged token through each replacement
and compares its line in the parsed preview. It still refuses to
move the observation itself. The optional Lean replay derives the
line comparison from the independently measured replacement
bytes. Explicit project position queries stay guarded separately.

Next check the assignments from a declaration-position observation
to its method or constant before deciding whether an edit can
keep that observed position.

## Associating a method location with its definition

The [method location replay](../locals/method_location_transport.rb) queries
`method(:marker)` in a subclass. CRuby identifies its owner and
the name of its original body. Prism supplies the byte positions
and lines of the matching declarations. The source edits keep
the parent declaration on line 2 and move a later override from
line 9 to line 10. Lean checks both transports and rejects using
the parent's location for the override.

The alias control has one explicit `def marker` on line 2.
The query reaches `Tray#redirected` through an alias and observes
the shifted line. Both the override and alias edits are refused.

The editor writes the inherited case after comparing every matching
visible definition's line. It refuses aliases, known dynamic definition
operations, replaced reflection methods and queries whose targets it
cannot identify. The next experiment checks a literal constant location
query with inherited and local definitions.

## Associating an explicit own-constant lookup with its definition

The [constant location replay](../locals/constant_location_transport.rb) checks
absolute receiver queries in separate CRuby processes. With explicit
`false`, the query sees the receiver's own constant. In the positive
case `Parent::MARKER` stays on line 2 while the same name in `Tray` moves.
Local extraction writes the reconstructed candidate and inlining
recovers the original bytes. Looking at `Tray` instead reveals the
shifted line. An inherited-only name gives `nil` with `false`; the
default and explicit `true` can return an inherited definition. A
later reopening and a multiline assignment check declaration selection
and the identifier's position separately.

The editor accepts this narrow lookup only with a unique unconditional
direct write in a top-level class. The complete project inventory can
supply the assignment in a different file. A name that may be rebound,
a competing declaration, qualified writes, known dynamic mutation,
and replaced lookup methods prevent the edit. The reparsed preview
checks the selected identifier's transported byte position and line.
The independent Lean replay applies the same-owner selection theorem
and the transport theorem at each edit of the positive case.

Next compare a declared ancestor chain with the ancestry CRuby actually
uses, including an included module and a Class reopening. Keep the
current refusal for inherited lookup until the inventory can establish
which declaration the runtime selected.

## Inherited constant lookup through one superclass

The [inherited constant replay](../locals/inherited_constant_location.rb)
runs the real CLI with the default checker (scarp where it is installed)
on eight layouts and observes each original and forced candidate in a
separate CRuby process. Only the plain one-step layout is written, and
inlining recovers the original bytes. An edit above the superclass's
declaration is refused as a moved line.

A module prepended to `Parent` is the case that motivated the guard.
Both declarations hold an equal string, yet `Tray.const_get(:MARKER)`
returns the module's object while `Tray.const_source_location(:MARKER)`
reports `Parent`'s line. The same holds on CRuby 3.3.6 and 3.4.8. An
included module, `Tray.autoload` and `Tray.const_set` each make CRuby
report their own line, which a forced edit in `Tray` moves by one. A
reopening of `Tray` keeps the location but is still refused, because
the CLI cannot see what a reopening adds.

The Lean certificate takes the order, both inventories, both files and
CRuby's two observations. The checker selects the declaration itself, so
the prepend layouts fail whether the extractor names `Mixin`, which the
ancestry selects, or `Parent`, which CRuby reports.

## An early exception before an extracted index

The [index exception replay](../locals/index_exception.rb) runs
`extract-local` on `offset()` in `receiver()[offset()]`. The command
refuses because the receiver runs first, and the files stay unchanged.
The same command writes `saved = offset()` before `"tea"[saved]` and
Scarp checks that edit. Forcing the refused move by hand still raises
`RuntimeError` (`"missing receiver"`) and records `[:offset, :receiver]`
instead of `[:receiver]`. The literal control returns `"t"` with
`[:offset]` on both sides.

The preservation argument is `Rbs.IndexException` in rbs-lean.
The Scarp call record is `script/index_exception.rb` there.
`pure_predecessor_preserves` needs a predecessor that returns one value
and the same state for every state. `failing_predecessor_skips_operand`
is the original expression when that predecessor raises. The concrete
theorems keep the exception and change the trace for every initial
trace. The proof does not derive purity from `inert_tree?`. That check,
starting with a safe-navigation operand, remains in rbs-lean and does
not change the constant-location exit test in the plan.

## An argument skipped by safe navigation

The [safe-navigation replay](../locals/safe_skip.rb) runs
`extract-local` on `item&.fetch(...)`. The command refuses `key()`
because `&.` may skip it when the receiver is nil, and the files stay
unchanged. It writes `saved = :tea` before `item&.fetch(saved)`, and
Scarp checks that edit. Forcing the refused move still returns nil
and records `[:key]` instead of `[]`. A hash `{ tea: "cup" }` returns
`"cup"` with `[:key]` on both sides. The symbol returns the same
value and no events before and after the write.

The preservation argument is `Rbs.SafeSkip` in rbs-lean.
`symbol_is_quiet` and `symbol_preserves` cover the symbol.
`absent_skips` and `forced_absent` cover the nil receiver.
The proof does not derive purity from `safe_symbol_argument?`.
That check, starting with `&&` and `||`, remains in rbs-lean and
does not change the constant-location exit test in the plan.

## Short-circuit operands

The [short-circuit replay](../locals/short_circuit.rb) runs
`extract-local` on the right operand of `&&` and of `||`. The
command refuses `key()` and `:tea`, and the files stay unchanged.
It writes `saved = :tea` before `item.fetch(saved)` when that
fetch is not under either operator, and Scarp checks that edit.
Forcing the effectful hoist keeps a false `&&` at false and a
true `||` at true, and records `[:key]`. The path that evaluates
the operand returns `"cup"` with `[:key]` either way.

The preservation argument is `Rbs.ShortCircuit` in rbs-lean.
`and_false_skips` and `or_true_skips` are the skipped paths.
`pure_preserves` is the symbol. The proof does not derive that
symbol from syntax. The next check is a block that can run more
than once, and it does not change the constant-location exit
test in the plan.

## A block that runs once per element

The [block replay](../locals/block_repeat.rb) inlines a local read
from `map`. The command refuses `saved = key()` because the read
is in the block and the value runs code. It writes
`item.fetch(:tea)` when the symbol is read once in the next
statement, and Scarp checks that edit. One element records
`[:key]` whether `key()` is inside the block or before it.
Two elements return `["cup", "cup"]` either way, with
`[:key, :key]` inside and `[:key]` outside. `extract-local` of
`key()` on its own line inside the block writes the assignment
there, so two elements still record two events.

The preservation argument is `Rbs.BlockRepeat` in rbs-lean.
`repeated_length` and `two_events` count one event per run.
`one_agrees` and `two_differs` separate one element from two.
`pure_preserves` is the symbol. The proof does not derive the
count from Prism. The next check is `next`, and it does not
change the constant-location exit test in the plan.

## An iteration that uses next

The [next replay](../locals/next_skip.rb) extracts `key()` from the
statement after `next`. The command writes `saved = key()` still
after `next`, and Scarp checks that edit. A nil element returns
`[""]` and records nothing. A present hash returns `["cup"]` and
records `[:key]`. `inline-local` refuses `saved = key()` when
`next` sits between the assignment and the read, so the files stay
unchanged. Forcing that hoist keeps `[""]` and records `[:key]`.
It writes `item.fetch(:tea)` when the symbol is the next statement,
and Scarp checks that edit. Both sides return `"cup"` and record
nothing.

The preservation argument is `Rbs.NextSkip` in rbs-lean.
`skip_quiet` is the skipped iteration. `run_effect` is the
completed one. `skip_hoist` and `skip_differs` are the forced
move. `pure_preserves` is the symbol. The proof does not derive
the skip from a Prism `NextNode`, and it has no `ensure`. The
next check is the shared call-site inventory on an extract and
inline round trip, and it does not change the constant-location
exit test in the plan.

## A call inventory for an extract and an inline

The [inventory replay](../signatures/call_site_inventory.rb) extracts
`pick()` from inside `use` and then inlines it. Both commands write,
and Scarp checks the edits. The extracted program still calls `use`
and `pick`, with `String` on `pick` and `Symbol` on `use`. The inline
restores the original bytes. A one-line `use(pick()) # $ String`
puts the comment on `use`, so `pick` has no explicit arguments.
CRuby returns `:tea` and `[:pick, :use]` for each source. Scarp types
both calls and does not report the explicit application.

The preservation argument is `Rbs.TypeArgumentInventory` in rbs-lean.
`preserved_iff` is the links and the arguments. `dropped_pick` is a
pairing that leaves out `pick`. `reused_pick` is the other program's
omission written onto this one. The proof does not treat a repeated
method name as an identity. The next check is two `pick` calls
distinguished by an argument role, and it does not change the
constant-location exit test in the plan.

## Two pick calls distinguished by a role

The [role replay](../signatures/pick_roles.rb) extracts
`pick(:inner)` from the argument of `pick(:outer)` and then
inlines it. Both commands write, and Scarp checks the edits.
The extracted program still calls `pick(:inner)` with `String`
and `pick(:outer)` with `Symbol`. The inline restores the
original bytes. CRuby returns `:inner` and `[:inner, :outer]`
for the original, the extract, and a copy of `Symbol` onto
the inner call. Scarp types both calls as `::Tray#pick` and
does not report the role or the explicit application.

The preservation argument is `Rbs.TypeArgumentRole` in rbs-lean.
`duplicate_method` is the shared method name. `method_name_only`
is a pairing that only names `pick`. `copied_arguments` is
`Symbol` written onto `inner`. The proof does not separate two
calls that share the role symbol. The next check is two
`pick(:same)` calls, identified by the selector's place, and
it does not change the constant-location exit test in the plan.

## Two pick(:same) calls at different places

The [place replay](../signatures/pick_places.rb) extracts the
`pick(:same)` that carries `String`. The other call keeps
`Symbol`. Scarp checks the edit. Both selectors remain. CRuby
returns `:same` and `[:same, :used, :same]` for the original,
the extract, and the exchanged comments. Scarp types both
calls as `::Tray#pick` and does not report the place.

The preservation argument is `Rbs.TypeArgumentPlace` in rbs-lean.
`one_selector` is one site for both selectors. `exchanged_arguments`
is the swapped comments. The retained selector's bytes stay
`pick`, and the moved selector's old place does not transport.
The proof does not follow a selector whose spelling changes.
The next check is an extract that changes the selector spelling,
and it does not change the constant-location exit test in the plan.

## Receiver's own constant under inherited lookup

`Tydy::ConstantLocation` now accepts `::Owner.const_source_location(:NAME)`
(and `true`) when `Owner` has one opening and declares the only direct
`NAME`, no `include` or `prepend` targets `Owner` or its superclass, and
that declaration keeps its file and line. The [inherited constant replay](../locals/inherited_constant_location.rb),
run with Scarp 0.1.0, adds three layouts: `receiver_own` (written when
only `Parent::MARKER` shifts), `receiver_own_moved` (refused with
`MOVES`; CRuby shifts `+1` under a forced edit), and
`receiver_own_included` (refused with `IDENTIFY` when `include Mixin`
is present on `Tray`, while CRuby still reports `Tray`'s line).

[ConstantLocation](../lean/ConstantLocation.lean) adds `receiver_direct`,
proving that a receiver's own declaration wins regardless of later
ancestors in the lookup order. [ConstantLocationShop](../lean/ConstantLocationShop.lean)
replays both written edits (`accepted` and `receiver_own_accepted`),
and Lean rejects nine bad inputs, including `receiver_own_moved` and
`receiver_own_wrong_owner`. The extractor still assumes closed project
files without external reopenings, mixins or dynamic constant rebinding.

## A selector the extract renames

The [spelling replay](../signatures/selector_spelling.rb) extracts
`pick(:same) # $ String`. The use becomes `saved`, and the
assignment is still spelled `pick`. Scarp checks the edit. CRuby
returns `:same` and `[:same, :used, :same]` before and after.
Scarp types both remaining `pick` calls as `::Tray#pick` returning
`::Symbol`.

The preservation argument is `Rbs.TypeArgumentSpelling` in rbs-lean.
`pick_to_saved` rejects pairing `pick` with `saved` while the type
arguments stay `String`. `pick_kept` is the selector that is still
`pick`. The proof does not treat the comment text as Scarp's return
type. The next check is that difference, and it does not change the
constant-location exit test in the plan.

## The comment text and Scarp's return type

The [comment replay](../signatures/comment_return.rb) extracts
`pick(:same) # $ String`. The comment stays `String`. Scarp
reports `::Symbol` for both `pick` calls. CRuby returns `:same`
and `[:same, :used, :same]` before and after.

The preservation argument is `Rbs.TypeArgumentComment` in rbs-lean.
`comment_stored_as_return` rejects storing `String` as the return
type. `return_stored_as_comment` rejects storing `::Symbol` as the
comment. The Ruby result in both rejected inventories is still
`same`. The proof does not compare the comment with Scarp's
argument type. The next check is that argument type, and it does
not change the constant-location exit test in the plan.

## The argument type is the role

The [argument replay](../signatures/argument_role.rb) extracts
`pick(:same) # $ String`. The comment stays `String`. Scarp
types each `pick` argument as `::Symbol` and the return as
`::Symbol`. CRuby returns `:same` and `[:same, :used, :same]`
before and after. That `:same` is the role that was passed.

The preservation argument is `Rbs.TypeArgumentArgument` in
rbs-lean. `comment_stored_as_argument` rejects storing `String`
as the argument type while the role value and the return stay.
`argument_stored_as_comment` rejects storing `::Symbol` as the
comment. The proof does not derive that `T` is absent from
either printed type. The next check is the comment exchange,
and it does not change the constant-location exit test in the plan.

## A comment exchange that cannot move the printed types

The [exchange replay](../signatures/comment_exchange.rb) compares
the original comments, the extract, and the exchanged comments.
Scarp prints `::Symbol` for each argument and the return on all
three, with no diagnostics. CRuby returns `:same` and
`[:same, :used, :same]` on all three.

The preservation argument is `Rbs.TypeArgumentOccurrence` in
rbs-lean. `exchange_keeps_arguments` and `exchange_keeps_return`
are the comment substitution. `changed_argument` and
`changed_return` reject a printed type that moves while the
role value stays. The model is not a parser of RBS. The next
check is `[T] (Symbol) -> T`, where the comment does change
the printed return, and it does not change the constant-location
exit test in the plan.

## Cross-file superclass under inherited lookup

`Tydy::ConstantLocation` now accepts a one-step superclass declared in
another project file when the subclass file loads it earlier via an
unconditional top-level `require_relative` and the superclass file
contains no `require` or `require_relative`. The
[inherited constant replay](../locals/inherited_constant_location.rb),
run with Scarp 0.1.0, adds five two-file layouts: `cross_file` (written
and inverted cleanly while CRuby keeps `["lib/parent.rb", 2]`),
`cross_file_missing_require` and `cross_file_reversed_require` (refused
with `IDENTIFY`), `cross_file_included` (refused with `IDENTIFY`; CRuby
reports `Mixin` in `lib/ticket.rb`), and `cross_file_parent_moved`
(refused with `MOVES`; forced edit shifts `lib/parent.rb` by `+1`).

[ConstantLocation](../lean/ConstantLocation.lean) adds
`other_file_preserves_position`, proving that editing another file
preserves a declaration's derived position.
[ConstantLocationShop](../lean/ConstantLocationShop.lean) replays all
three written edits (`accepted`, `receiver_own_accepted`, and
`cross_file_accepted`), and Lean rejects eleven bad inputs including
`cross_file_parent_moved` and `cross_file_wrong_file`.

## A return that follows the comment

The [instantiation replay](../signatures/instantiated_return.rb) runs
`[T] (Symbol) -> T` with comments `String` and `Symbol`. Scarp prints
`::String` and `::Symbol`. The argument stays `::Symbol`. Both
comments report `Ruby::MethodBodyTypeMismatch` because the body has
type `::Symbol` and the method is declared as `T`. CRuby returns
`:same` and `[:same]` for both.

The preservation argument is `Rbs.TypeArgumentInstantiation` in
rbs-lean. `return_follows_comment` is the substitution.
`string_not_symbol` rejects keeping `::Symbol` as the return of the
`String` comment while the role value stays. The proof does not read
the mismatch message as the call's return. The next check is that
message, and it does not change the constant-location exit test in
the plan.

## `ensure` cleanup order and `Exception#cause`

The [ensure cleanup replay](../calls/ensure_cleanup.rb), run with Scarp 0.1.0,
exercises `extract-local`, `inline-local`, `extract`, and `inline` around
`begin ... ensure` across all four `(fail_body, fail_cleanup)` states.
`extract-local` and `inline-local` inside `ensure`, as well as `extract` of
the whole `begin ... ensure` block into a private helper, write cleanly and
keep CRuby 3.4.8's return value, exception class, `Exception#cause`
(`PrimaryError` when both body and cleanup raise), and cleanup log unchanged.

Moving a setup call from before `begin` into `ensure` with `inline-local`,
hoisting a second operand before an earlier cleanup call with `extract-local`,
and inlining a method whose body carries `ensure` are all refused with Ruby
and RBS bytes unchanged. Forced edits confirm the failures in CRuby: moving
`prepare` into `ensure` changes the log from `[:prepare, :work, :finish]` to
`[:work, :prepare, :finish]` when the body raises, and turns `CleanupError`
with `cause = nil` (`[:prepare]`) into `CleanupError` with
`cause = PrimaryError` (`[:work, :prepare]`) when both raise; hoisting
`prepare` before `step` swaps the cleanup order from `[:work, :step, :prepare, :finish]`
to `[:work, :prepare, :step, :finish]` and adds `:prepare` before `StepError`.

[EnsureCleanup](../lean/EnsureCleanup.lean) formalizes `begin ... ensure`
evaluation with pending-exception `cause` propagation (`before_raise_skips_ensure`,
`ensure_replaces_with_cause`, `ensure_preserves_pending`,
`move_before_into_ensure_changes_cause`, `swap_ensure_order_changes_log`, and
`preserved`), replays all twelve written states and four forced counterexamples
via Prism AST extraction, and rejects missing or fabricated observations
(`missing_rejected`, `fabricated_rejected`). It does not change the
constant-location exit test in the plan.

## `move-constant` and `inline-constant` under `const_source_location` and `defined?`

The [constant observer replay](../constants/constant_observer.rb), run with
Scarp 0.1.0, tests `move-constant` and `inline-constant` on `Tea::RATE` when
project code observes `Tea.const_source_location(:RATE)`,
`Tea.const_source_location("RATE")`, or `defined?(Tea::RATE)`. All six
observer-bearing edits are refused by the CLI with Ruby and RBS bytes
unchanged, while both passing controls without observers write cleanly and
keep CRuby 3.4.8's `Tea.new.value == 7`.

Forced edits confirm the changed CRuby observations: moving `Tea::RATE` to
`Jam::RATE` or inlining it changes `Tea.const_source_location(:RATE)` and
`Tea.const_source_location("RATE")` from `["lib/tea.rb", 4]` to `nil`;
moving `Tea::RATE` changes `defined?(Tea::RATE)` from `"constant"` to `nil`,
and inlining it changes `defined?(Tea::RATE)` to `defined?(7)` (`"expression"`).

[ConstantObserver](../lean/ConstantObserver.lean) formalizes the declaration
inventory and observer queries (`move_changes_source_location`,
`inline_changes_source_location`, `move_changes_defined`,
`inline_changes_defined_to_literal`, `read_preserved_by_move`,
`read_preserved_by_inline`, and `preserved`), replays all six forced
counterexamples and both passing controls from Prism AST extraction, and
rejects missing or fabricated observations (`missing_rejected`,
`fabricated_rejected`). It does not change the constant-location exit test
in the plan.

## A comment exchange that moves the printed return

The [return exchange replay](../signatures/return_exchange.rb) puts
both comments on one `[T] (Symbol) -> T`. Scarp prints `::String`
for `String` and `::Symbol` for `Symbol`, with no diagnostics.
`extract-local` writes `saved = pick(:same) # $ String` and
`inline-local` restores the original bytes. Both commands check
the edit. Exchanging the comments exchanges the printed returns.
CRuby returns `:same` and `[:same, :used, :same]` for the original,
the extract, and the exchange.

[ReturnExchange](../lean/ReturnExchange.lean) proves that a comment
which prints `"::"` plus itself cannot keep the other comment's
return (`exchange_moves`, `swapped_print`). `extract_keeps` is the
written edit. `exchange_keeps_runtime` is the role value, and
`exchange_moves_print` is the swapped returns. The proof does not
read the comment out of the file. The mismatch-message check named
above stays next, and it does not change the constant-location
exit test in the plan.

## The mismatch message is not the call return

The [mismatch replay](../signatures/mismatch_message.rb) runs both
comments. The message names the body `::Symbol` and the declaration
`T`, and it does not name `::String`. The `String` call returns
`::String`. The `Symbol` call returns `::Symbol`. CRuby returns
`:same` and `[:same]` for both.

The preservation argument is `Rbs.TypeArgumentMismatch` in rbs-lean.
`string_call_is_not_the_body` rejects reading the body as the
`String` call's return while the role value stays.
`symbol_call_matches_the_body` is the call the message does match.
The proof does not locate the diagnostic. The next check is that
range, and it does not change the constant-location exit test in
the plan.

## `rename` dispatch under `include`, `prepend`, and `super`

The [mixin super replay](../rename/mixin_super.rb), run with Scarp 0.1.0,
tests `tydy rename Base#total price_total` across `include` + `super`
(`ancestors = [Item, Discount, Base]`) and `prepend` + `super`
(`ancestors = [Wrapper, Item, Base]`). Both fresh renames return
`written` / `proven`, rename all three family definitions and the call,
and preserve CRuby 3.4.8's return value and `TracePoint` `super` trace
(`105` / `["Item", "Discount", "Base"]` and `220` / `["Wrapper", "Item", "Base"]`).

When `Discount` or `Wrapper` already defines `price_total`, `tydy rename`
refuses (`::Item#price_total already exists`) with Ruby and RBS unchanged.
Forced edits demonstrate four dispatch failures in CRuby: omitting `Discount`
or `Wrapper` from the rename skips the mixin (`110` / `["Item", "Base"]`),
an `include` collision intercepts `super` (`10` / `["Item", "Discount"]`),
and a `prepend` collision shadows `Item` entirely (`0` / `["Wrapper"]`).

[MixinSuper](../lean/MixinSuper.lean) models `prepend` / `include` /
superclass linearization and `super` chain evaluation, proves general
preservation for any fresh destination along any chain
(`rename_preserves_chain`, `prepend_before_self`,
`include_between_self_and_parent`, `prepend_shadow_breaks_dispatch`,
`include_shadow_breaks_super`, `omitted_mixin_breaks_super`, `preserved`),
replays both written chains and all four forced counterexamples from Prism
extraction, and rejects missing or wrong-owner traces (`missing_rejected`,
`wrong_owner_rejected`). It does not change the constant-location exit test
in the plan.

## Multi-step class inheritance under inherited lookup

`Tydy::ConstantLocation` now walks any finite single-opening superclass
chain starting at the receiver until the first class that directly
declares the constant, requiring each step to be established earlier in
the same file or via an unconditional top-level `require_relative` and
refusing any `include` or `prepend` targeting any class in that prefix.
The [inherited constant replay](../locals/inherited_constant_location.rb),
run with Scarp 0.1.0, adds four two-step layouts (`Parent -> Middle -> Tray`):
`two_step` (written and inverted cleanly), `two_step_moved` (refused with
`MOVES`; CRuby shifts `+1`), `two_step_middle_included` (refused with
`IDENTIFY`; CRuby reports `Mixin`), and `two_step_middle_reopened`
(refused with `IDENTIFY`).

[ConstantLocation](../lean/ConstantLocation.lean) adds
`skip_absent_prefix`, generalizing `inherited_step` to any finite prefix
of classes without the constant.
[ConstantLocationShop](../lean/ConstantLocationShop.lean) replays all
four written edits (`accepted`, `receiver_own_accepted`,
`cross_file_accepted`, and `two_step_accepted`), and Lean rejects
thirteen bad inputs including `two_step_moved` and
`two_step_missing_after`.

## CRLF and multibyte UTF-8 byte/line transport

The [CRLF UTF-8 transport replay](../source/crlf_utf8_transport.rb), run with
Scarp 0.1.0, exercises `extract-local` and `inline-local` on CRLF (`\r\n`)
files with multibyte UTF-8 comments and string literals (`# 日本語コメント🍀`,
`"お茶🍵"`) alongside `Method#source_location` and `__LINE__`. When the
observed site precedes the edited line, both `extract-local` and
`inline-local` write cleanly, preserve CRLF endings on every line, and keep
CRuby 3.4.8's `["lib/tea.rb", 4]` / `["lib/tea.rb", 8]` and `"お茶🍵!"`
unchanged.

When `source_location` or `__LINE__` follows the edited line, both commands
refuse with Ruby and RBS bytes unchanged; forced edits shift `source_location`
(`7 <-> 8`) and `__LINE__` (`11 -> 12`) in CRuby.
[ByteLineTransport](../lean/ByteLineTransport.lean) proves byte-level line
preservation and CRLF consistency (`preserved`, `prefix_preserves_line`,
`non_lf_no_line_advance`, `stale_offset_rejected`, `missing_line_rejected`,
`line_mismatch_rejected`, `bare_lf_rejected`) directly on raw `List UInt8`
bytes, replays all three accepted edits and three forced shifts, and rejects
stale offsets, missing line observations, and bare-LF corruption. It does not
change the constant-location exit test in the plan.

## The mismatch range is the method name

The [range replay](../signatures/mismatch_range.rb) runs both
comments on `[T] (Symbol) -> T`. Scarp reports
`Ruby::MethodBodyTypeMismatch` on `pick` in `def pick`, line 6,
columns 6 to 10. The call `pick(:same)` is line 11, columns 4
to 15. Both comments share the definition span. `String` prints
`::String` and `Symbol` prints `::Symbol`. CRuby returns `:same`
and `[:same]` for both.

[MismatchRange](../lean/MismatchRange.lean) proves a span that is
not the call is not an inventory of that call (`distinct_place`,
`definition_is_not_call`). `reading_definition_as_call` is the
definition span stored as the call while the role value stays.
The columns are the ones Scarp reported for this file. The proof
does not read them from the bytes. The next check is a line
inserted above `def pick`, which moves the diagnostic line and
leaves the printed return, and it does not change the
constant-location exit test in the plan.

## `pull-up` and `push-down` visibility, override, and `super` guards

The [pull-up and push-down replay](../calls/pull_push_guards.rb), run with
Scarp 0.1.0, verifies `tydy pull-up` and `tydy push-down` between `Base` and
`Gift < Base`. Pulling up `Gift#total` (calling `Base#base_fee`) and pushing
`Base#total` back down to `Gift` when only `Gift` calls it both write cleanly
and preserve CRuby 3.4.8's `Gift.new.total == 15`.

Three unsafe moves are refused with Ruby and RBS bytes unchanged: pulling up
a `super`-calling override (`overrides or is overridden`), pulling up a body
that calls a `Gift`-only private helper `wrap_fee` (`which ::Base does not have`),
and pushing `Base#total` down when a `Base` caller invokes it
(`a call on ::Base would lose the method`). Forced bad moves raise
`NoMethodError` / `NameError` in CRuby (`Gift.new.total` on pulled-up `super`,
`Base.new.total` on missing `wrap_fee`, and `Base.new.total` after push-down).
[HierarchyMove](../lean/HierarchyMove.lean) proves the preservation and
failure properties (`preserved`, `pull_up_preserves_subclass`,
`push_down_preserves_subclass`, `pull_up_super_breaks`,
`pull_up_missing_helper_breaks_base`, `push_down_breaks_base_caller`,
`missing_rejected`, `fabricated_rejected`) and replays every written edit,
forced counterexample, and fabricated observation from Prism extraction.
It does not change the constant-location exit test in the plan.

## A blank line moves the mismatch

The [shift replay](../signatures/mismatch_shift.rb) inserts one
blank line above `def pick`. The diagnostic moves from line 6 to
line 7. The columns stay 6 and 10, still the bytes `pick`. The
call moves from line 11 to line 12. `String` still prints
`::String` and `Symbol` still prints `::Symbol`. CRuby returns
`:same` and `[:same]` before and after the blank line.

[MismatchShift](../lean/MismatchShift.lean) proves a line plus one
is a different line (`one_step`, `line_moves`). `string_shifts`
and `symbol_shifts` are the measured returns. `stale_string`
keeps line 6 after the insertion while the role value stays.
`columns_stay` is the unchanged column pair. The proof does not
read the file. It does not change the constant-location exit
test in the plan.

## A sibling constant moves with RATE

The [sibling replay](../constants/sibling_line.rb) asks
`Tea.const_source_location(:OTHER)` while `OTHER` sits under
`RATE`. The query does not name `RATE`, so `move-constant` and
`inline-constant` both write and Scarp checks them. CRuby reports
`OTHER` on line 5 before either edit. Moving `RATE` into `Jam`
reports line 6. Inlining `RATE` reports line 4. `value` stays 7.

[SiblingLine](../lean/SiblingLine.lean) proves a changed line is
not the same location while the value stays (`changed_line`,
`move_shifts`, `inline_shifts`). `same_line` is the unedited
pair. `move_delta` and `inline_delta` are the measured steps.
The proof does not read the file. The command still writes,
because the existing refusal only sees a literal that names
`RATE`. It does not change the constant-location exit test in
the plan.

## `rescue` / `else` branch selection and `$!` preservation

The [rescue/else replay](../calls/rescue_else.rb), run with Scarp 0.1.0,
verifies `extract-local`, `inline-local`, and `extract` around
`begin ... rescue ArgumentError ... else` across three CRuby 3.4.8 execution
modes: normal exit (running `else` and returning `16`), rescued `ArgumentError`
(skipping `else` and observing `bang:bad_arg` via `$!`), and unrescued
`KeyError` (propagating out of `begin`). All three written edits preserve all
three CRuby traces and return values.

Two unsafe edits are refused with bytes unchanged: `inline-local` of the
raising setup `sv` across `begin`/`rescue`/`else` and `inline-local` of a
reassigned variable across `rescue`. Forced bad edits demonstrate both
divergences in CRuby: moving raising setup inside `begin` causes `setup_boom`
to be caught by `rescue ArgumentError` instead of propagating unrescued, and
reading `$!` outside `rescue` observes `after:none` instead of `bang:bad_arg`.
[RescueElse](../lean/RescueElse.lean) proves `normal_runs_else`,
`rescued_skips_else_and_binds_error`, `unrescued_propagates`,
`moving_raising_setup_into_begin_breaks`,
`inlining_across_rescue_changes_dollar_bang`, `preserved`, `missing_rejected`,
and `fabricated_rejected`, and replays all 9 written states, 2 forced
counterexamples, and 2 missing/fabricated rejections. It does not change the
constant-location exit test in the plan.

## Guarding sibling constant lines under `move-constant` and `inline-constant`

`InlineConstant#preserves_constant_locations?` (inherited by `MoveConstant`)
now checks whether removing or inserting a constant assignment shifts the line
of any sibling constant observed by `const_source_location` in the project.
Re-running [the sibling replay](../constants/sibling_line.rb) with Scarp 0.1.0
confirms that both `move-constant` and `inline-constant` now refuse when
`Tea.const_source_location(:OTHER)` observes `OTHER` at line 5 (naming lines
5 -> 6 and 5 -> 4 in the blocker reason) while leaving Ruby and RBS bytes
unchanged. Passing controls without the query still write cleanly, and forced
edits still reproduce the CRuby 3.4.8 line shifts (5 -> 6 and 5 -> 4) matching
[SiblingLine](../lean/SiblingLine.lean). It does not change the
constant-location exit test in the plan.

## Two mixins, explicit super, and a missing superclass method

The [chain replay](../rename/mixin_chain.rb) renames through two
includes and two prepends. `include Discount` then `include Extra`
linearizes as `Item, Extra, Discount, Base`. `prepend Wrapper`
then `prepend Shell` linearizes as `Shell, Wrapper, Item, Base`.
Both use `super(n)` or `super + k`. Scarp checks the writes.
CRuby returns 11 with `["Item", "Extra", "Discount", "Base"]`,
and 113 with `["Shell", "Wrapper", "Item", "Base"]`, before and
after the rename.

`Item#total` that calls `super` when `Base` defines nothing raises
`NoMethodError` (`super: no superclass method`) after entering
`Item` only. The rename writes, and the same error names
`price_total`. `super()` when `Base#total` takes one argument is
refused, because Scarp cannot resolve the call, and the files stay
unchanged. CRuby raises `ArgumentError` (`given 0, expected 1`).

[MixinSuper](../lean/MixinSuper.lean) adds `later_include_precedes`,
`later_prepend_precedes`, `two_include_value`, `two_prepend_value`,
and `no_superclass_method`. `rename_preserves_chain` is the written
pairs. The model has no argument count, so the `super()` refusal
stays in the replay. It does not change the constant-location
exit test in the plan.

## Nested namespace `const_source_location` and lexical shadowing

`ConstantLocation` in `lib/tydy/constant_location.rb` now tracks fully-qualified
nested class paths (`::A::B`) collected from statically nested `module`/`class`
bodies while continuing to reject lexical receivers (`B.const_source_location`)
and relative paths (`A::B.const_source_location`). The
[nested constant-location replay](../locals/nested_constant_location.rb), run
with Scarp 0.1.0 and CRuby 3.4.8, verifies that `extract-local` writes cleanly
for both `::A::Base.const_source_location(:MARKER, false)` and inherited
`::A::Sub.const_source_location(:MARKER)` (preserving line 3), while refusing
both a shifted `::A::B::MARKER` (line 10 -> 11 under a forced edit) and lexical
`B.const_source_location(:MARKER)` inside `module A` where `::A::B` shadows
top-level `::B` (CRuby reports line 10 for lexical `B` vs line 2 for `::B`).
[ConstantLocation](../lean/ConstantLocation.lean) adds
`lexical_shadow_diverges` and replays all written edits and forced
counterexamples. It does not change the constant-location exit test in the plan.

## A blank line below the method leaves the mismatch

The [gap replay](../signatures/mismatch_gap.rb) inserts one blank
line after `def pick` and before `pick(:same)`. Scarp keeps
`Ruby::MethodBodyTypeMismatch` on line 6 and moves the call from
line 11 to line 12. Both comments keep their printed returns.
CRuby returns `:same` and records `[:same]`.
[MismatchGap](../lean/MismatchGap.lean) rejects line 7 while the
role value stays `same`. The same lines are `Rbs.MismatchGap` in
rbs-lean. It does not change the constant-location exit test in
the plan.
