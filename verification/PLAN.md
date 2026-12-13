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

**Inheritance chain, already recorded.** The [inherited constant replay](locals/inherited_constant_location.rb)
now covers any finite class-only inheritance chain (including the
receiver's own direct declaration, a one-step same-file or cross-file
superclass, and a two-step chain `Parent -> Middle -> Tray`), all
checked with `scarp`.

- *CLI verdict.* `extract-local` and `inline-local` walk the
  single-opening superclass chain starting at the receiver until the
  first class that directly declares `MARKER`. Each class in that
  prefix must have one opening, no `include` or `prepend` targeting it
  (or the defining owner's direct superclass), and each superclass step
  must be established earlier in the same file or via an unconditional
  top-level `require_relative` (with no `require` or `require_relative`
  in the superclass file). The selected declaration must keep its file
  and line. Intermediate mixins, intermediate reopenings, missing or
  reversed `require_relative`, and moving the selected declaration are
  refused without modifying files.
- *CRuby observation (3.4.8).* On `Parent -> Middle -> Tray`, CRuby
  reports `Parent`'s unchanged line before and after extracting in
  `Tray`. Moving `Parent::MARKER` shifts the reported line by `+1`.
  Adding `include Mixin` to `Middle` switches CRuby to `Mixin` while
  the CLI refuses with `IDENTIFY`. Single-file `receiver_own`, two-file
  `cross_file`, `prepend`, `autoload`, and `const_set` observations
  remain covered.
- *Lean guarantee.* [ConstantLocation](lean/ConstantLocation.lean)
  now proves `skip_absent_prefix` (any finite prefix of classes lacking
  `name` is skipped to the first remaining ancestor), alongside
  `receiver_direct`, `inherited_step`, `other_file_preserves_position`,
  and `preserved`. The [certificate](lean/ConstantLocationShop.lean)
  replays all four written edits (`accepted`, `receiver_own_accepted`,
  `cross_file_accepted`, and `two_step_accepted`), and the replay
  checks that thirteen bad inputs fail `decide` (including
  `two_step_moved`, `two_step_missing_after`, `cross_file_parent_moved`,
  `cross_file_wrong_file`, `receiver_own_moved`,
  `receiver_own_wrong_owner`, missing observations, moved lines, and
  both prepend layouts).
- *Extractor assumptions.* The project files are the whole program:
  no gem or unlisted file reopens the classes, mixes in a module or
  rebinds the constant. Cross-file load order is established only from
  an unconditional top-level `require_relative` before the subclass
  with no `require`/`require_relative` in the superclass file. The
  lookup order (`[Tray, Parent]` or `[Tray, Middle, Parent]`) is
  derived from the source and compared with `Tray.ancestors` in the
  replay, not in the CLI. Prism supplies the declaration offsets.

**What changed.** On the ancestor `prepend` layout, `extract-local`
writes nothing. The blocker is
`cannot identify the declaration for const_source_location in lib/tray.rb (const_get selects Mixin, const_source_location selects Parent)`.
`include Mixin` on `Tray` stays refused and names `Mixin` for
both lookups. Scarp checkout `f0960e1` checked the calls. CRuby still
returns the mixin value for `const_get` and the parent line for
`const_source_location` on the prepend layout.
`ancestor_prepend_diverges` and `receiver_include_agrees` are the
shared orders.

**Next action.** None for this decision. Receiver-only `include`
stays refused.

**Exit test.** Done. The refusal boundary is recorded here.

**Decision.** Keep the write refused. `receiver_include_agrees`
says `const_get` and `const_source_location` both select `Mixin`.
The supported fragment does not check that included declaration's
line, so the edit is outside it. The blocker names the same owner
twice. A dynamic `include`, an include on an ancestor, a reopening,
and `autoload` keep the plain refusal.

**Assumptions.** The include is one direct call in the receiver's
only opening, and the module defines the constant once. The proof
does not read `ancestors` from Ruby. Method redefinition and
asynchronous exceptions stay outside.

## Evidence recorded for two constant lookup orders

[Two constant lookup orders](notes/experiments.md#two-constant-lookup-orders)
records the prepend and include layouts, the CRuby lines, and
`ancestor_prepend_diverges` with `receiver_include_agrees`.
It does not change the next action above.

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

## Evidence recorded for an instantiated return

[A return that follows the comment](notes/experiments.md#a-return-that-follows-the-comment)
records the two comments on `[T] (Symbol) -> T`, the shared body
diagnostic, and the `Rbs.TypeArgumentInstantiation` theorems. It does
not change the next action above.

## Evidence recorded for a return exchange

[A comment exchange that moves the printed return](notes/experiments.md#a-comment-exchange-that-moves-the-printed-return)
records the extract, the inline, and the exchanged comments on
`[T] (Symbol) -> T`, and the `ReturnExchange` theorems. It does not
change the next action above.

## Evidence recorded for the mismatch message

[The mismatch message is not the call return](notes/experiments.md#the-mismatch-message-is-not-the-call-return)
records the shared message, the two printed returns, and the
`Rbs.TypeArgumentMismatch` theorems. It does not change the next action
above.

## Evidence recorded for a mismatch range

[The mismatch range is the method name](notes/experiments.md#the-mismatch-range-is-the-method-name)
records the shared definition span, the call span, and the
`MismatchRange` theorems. The same spans are
`Rbs.MismatchPlace` in rbs-lean. It does not change the next
action above.

## Evidence recorded for a shifted mismatch

[A blank line moves the mismatch](notes/experiments.md#a-blank-line-moves-the-mismatch)
records the line shift, the unchanged columns and printed return,
and the `MismatchShift` theorems. The same lines are
`Rbs.MismatchShift` in rbs-lean. It does not change the next
action above.

## Evidence recorded for a mismatch below the method

[A blank line below the method leaves the mismatch](notes/experiments.md#a-blank-line-below-the-method-leaves-the-mismatch)
records the diagnostic staying on line 6, the call moving to
line 12, and the `MismatchGap` theorems. The same lines are
`Rbs.MismatchGap` in rbs-lean. It does not change the next
action above.

## Evidence recorded for a sibling constant

[A sibling constant moves with RATE](notes/experiments.md#a-sibling-constant-moves-with-rate)
records that `const_source_location(:OTHER)` does not stop
`move-constant` or `inline-constant`, and the `SiblingLine`
theorems. It does not change the next action above.

## Evidence recorded for two mixin chains

[Two mixins, explicit super, and a missing superclass method](notes/history.md#two-mixins-explicit-super-and-a-missing-superclass-method)
records the later-mixin-first order, the preserved traces, and the
`MixinSuper` order theorems. It does not change the next action above.

## Evidence recorded for nested namespace `const_source_location`

[Nested namespace `const_source_location` and lexical shadowing](notes/history.md#nested-namespace-const_source_location-and-lexical-shadowing)
records that `::A::B.const_source_location(:MARKER, false)` and inherited
`::A::Sub.const_source_location(:MARKER)` write cleanly when the selected
declaration keeps its line, while shifted nested declarations and lexical
`B.const_source_location(:MARKER)` shadowed by `::A::B` are refused, with
`ConstantLocation.lexical_shadow_diverges` proved in Lean. It does not change
the next action above.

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
