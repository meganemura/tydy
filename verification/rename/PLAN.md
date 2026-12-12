# Rename verification plan

For each receiver and call site, ask which class supplies the method before
and after the edit. A successful invocation can still reach the wrong method.
This experiment checks that observation without changing the gem's verdicts.

## How to review a change

1. State the Ruby behavior, the model assumptions and the intended family.
   Obtain the expected family independently of the rename plan.
2. Prove the executable test agrees with the specification. Check proof
   dependencies and test the JSON interface on malformed input.
3. Exercise a real rewrite on a temporary app, a deliberately broken edit,
   and a refusal. For refusals compare the input files byte for byte.
4. Record the observed result and the next untested assumption here.
   See the [run instructions](README.md) for commands.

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

**Next experiment.** Deliberately omit a conflicting method from RBS.
Compare declarations with Ruby definitions and refuse when the observed
path cannot establish freshness. Then check whether each actual edit
satisfies the theorem's premises, including unedited calls. Keep dynamic
name observations and generated methods explicit as limits.

## Later decisions

- Test an included module and a prepended module separately. Record Ruby's
  actual lookup order before extending the model. Model `super` only after
  specifying where the next lookup starts.
- If longer hierarchies and modules make enumeration too expensive, try
  generated tests with shrinking. Preserve small reproducers as fixtures.
- Evaluate another refactoring only after specifying what it should preserve.
  Moving a method can deliberately change the owner.
