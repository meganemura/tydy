# Lean adoption plan for tydy

See the [research goals](../docs/goals.md) for the long-term scope and the
[repository skill](../.agents/skills/tydy-lean-verification/SKILL.md) for the iteration procedure.

## Goal

Make each supported rewrite explain why its observable behavior is preserved.
Start with a rename of ordinary instance methods. A checker should eventually
take the actual before and after programs and either justify the particular
edit under stated assumptions, point to a violation, or say which evidence
is missing. Keep the existing CLI verdict separate from this guarantee.

## Current decision

**What changed.** The [inherited constant replay](locals/inherited_constant_location.rb)
now covers both the direct superclass and the receiver's own direct
declaration under `::Tray.const_source_location(:MARKER)` (and `true`),
checked with `scarp`.

- *CLI verdict.* `extract-local` and `inline-local` write when `Tray`
  has one opening and either: (1) declares the only direct `MARKER` on
  `Tray`, no `include` or `prepend` targets `Tray` or its superclass,
  and `Tray::MARKER` keeps its file and line (even when a later edit
  moves `Parent::MARKER`), or (2) declares no `MARKER` and names a
  top-level superclass opened once earlier in the same file with the
  only direct `MARKER`, with no `include` or `prepend` targeting either
  class and that declaration keeping its file and line. Otherwise the
  existing refusals apply and leave Ruby and RBS bytes unchanged.
- *CRuby observation (3.4.8).* When `Tray` declares its own `MARKER`
  and a later edit shifts only `Parent::MARKER`, CRuby reports `Tray`'s
  unchanged line before and after. Moving `Tray::MARKER` shifts the
  reported line by `+1`. Adding `include Mixin` to `Tray` keeps CRuby
  on `Tray`'s line while the CLI refuses conservatively. When `Parent`
  prepends `Mixin` with an equal `MARKER`, `Tray.const_get` returns
  `Mixin`'s object while `Tray.const_source_location` reports `Parent`'s
  line. An included module (without a receiver declaration), an autoload
  and a `const_set` each take over the reported location.
- *Lean guarantee.* [ConstantLocation](lean/ConstantLocation.lean)
  recomputes the selected declaration from the lookup order and the
  inventory, derives its line from the file bytes, and requires CRuby's
  observation to match on both sides. `receiver_direct` proves that a
  receiver's own declaration wins regardless of later ancestors in the
  lookup order, pairing with `inherited_step`. `preserved` proves that
  an accepted pair reports the same file and line and that the model
  predicts both observations. The [certificate](lean/ConstantLocationShop.lean)
  replays both written edits (`accepted` and `receiver_own_accepted`),
  and the replay checks that nine bad inputs fail `decide` (including
  `receiver_own_moved`, `receiver_own_wrong_owner`, missing
  observations, moved lines, and both prepend layouts).
- *Extractor assumptions.* The project files are the whole program:
  no gem or unlisted file reopens the classes, mixes in a module or
  rebinds the constant. The lookup order `[Tray, Parent]` is derived
  from the source and compared with `Tray.ancestors` in the replay,
  not in the CLI. Prism supplies the declaration offsets.

**Next action.** Allow a superclass in another project file under
inherited `const_source_location` when the extractor can mechanically
establish load order, uniqueness and absence of mixins or rebindings
(`tydy-39`).

**Exit test.** A two-file replay where `Parent::MARKER` is loaded
before `Tray < Parent` writes an edit in `Tray`'s file, while an
unestablished or reversed load order, a cross-file reopening, or a
mixin is refused with matching CRuby observations and Lean rejects
wrong-owner and moved-line claims.

**Waits.** Mixins stay refused: CRuby's location lookup and
`const_get` disagree under `prepend`, and the model has no rule for
either. The shared model needs that rule before a mixin can be allowed.

## Evidence recorded for index extraction

[An early exception before an extracted index](notes/experiments.md#an-early-exception-before-an-extracted-index)
records the `extract-local` cases, the forced counterexample, and the
`Rbs.IndexException` theorems. It does not change the next action above.

## Evidence recorded for safe navigation

[An argument skipped by safe navigation](notes/experiments.md#an-argument-skipped-by-safe-navigation)
records the `extract-local` cases for `&.`, the forced counterexample,
and the `Rbs.SafeSkip` theorems. It does not change the next action above.

## Evidence recorded for short-circuit operands

[Short-circuit operands](notes/experiments.md#short-circuit-operands)
records the `extract-local` cases, the forced counterexample, and the
`Rbs.ShortCircuit` theorems. It does not change the next action above.

## Evidence recorded for a repeated block

[A block that runs once per element](notes/experiments.md#a-block-that-runs-once-per-element)
records the inline refusal, the pure write, and the `Rbs.BlockRepeat`
theorems. It does not change the next action above.

## Evidence recorded for next

[An iteration that uses next](notes/experiments.md#an-iteration-that-uses-next)
records the extract that stays after `next`, the inline refusal, the
pure write, and the `Rbs.NextSkip` theorems. It does not change the
next action above.

## Evidence recorded for a call inventory

[A call inventory for an extract and an inline](notes/experiments.md#a-call-inventory-for-an-extract-and-an-inline)
records the extract and inline of `pick()` inside `use`, the omitted
`pick` on the one-line form, and the `Rbs.TypeArgumentInventory`
theorems. It does not change the next action above.

## Evidence recorded for two pick roles

[Two pick calls distinguished by a role](notes/experiments.md#two-pick-calls-distinguished-by-a-role)
records the extract and inline of `pick(:inner)`, the method-name
pairing that does not cover the roles, and the `Rbs.TypeArgumentRole`
theorems. It does not change the next action above.

## Evidence recorded for selector places

[Two pick(:same) calls at different places](notes/experiments.md#two-picksame-calls-at-different-places)
records the extract of one `pick(:same)`, the retained selector's
bytes, and the `Rbs.TypeArgumentPlace` theorems. It does not change
the next action above.

## Evidence recorded for selector spelling

[A selector the extract renames](notes/experiments.md#a-selector-the-extract-renames)
records the extract that replaces `pick` with `saved`, the unchanged
Ruby result, and the `Rbs.TypeArgumentSpelling` theorems. It does not
change the next action above.

## Evidence recorded for the comment and the return type

[The comment text and Scarp's return type](notes/experiments.md#the-comment-text-and-scarps-return-type)
records the comment `String`, the reported return `::Symbol`, and the
`Rbs.TypeArgumentComment` theorems. It does not change the next action
above.

## Evidence recorded for the argument type

[The argument type is the role](notes/experiments.md#the-argument-type-is-the-role)
records the comment `String`, the argument type `::Symbol`, the role
value `:same`, and the `Rbs.TypeArgumentArgument` theorems. It does not
change the next action above.

## Evidence recorded for a comment exchange

[A comment exchange that cannot move the printed types](notes/experiments.md#a-comment-exchange-that-cannot-move-the-printed-types)
records the original, the extract, and the exchanged comments, and the
`Rbs.TypeArgumentOccurrence` theorems. It does not change the next
action above.

## Route to stronger guarantees

1. Connect the theorem to edits. Validate one call path, then reconstruct
   all supported paths and call sites independently from Ruby and RBS.
   Deliberately remove a path. Require an incomplete-evidence result.
2. Account for behavior. Define a small Ruby fragment and its observations
   (return value, exception and effects). Reject name observation or
   unmodelled dispatch. Prove preservation for that fragment and compare
   before and after executions with CRuby. Dispatch alone cannot do this.
3. Expand one feature at a time. Model include, prepend and super separately.
   Keep traces of shadowing and failed lookups. Only add a feature when
   the validator also checks its assumptions on edited programs.
4. Integrate in stages. Run a development check in CI before offering users
   replayable Lean proof files. Check that a planted bad edit fails. Require a
   separate preservation claim before extending to another refactoring.

## Working agreement

Each iteration starts with one falsifiable claim and a way to break it.
Run a real transformation plus a counterexample. Before expanding scope,
replace the current decision with what changed, which work moves first,
which work waits and the next exit test. Record the reasoning in Git.
Keep fixtures and measurements in [the experiment history](notes/history.md).
