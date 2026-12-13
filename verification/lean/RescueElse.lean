/-
Formalization of Ruby `begin ... rescue ... else` branch selection and `$!`
preservation across `extract-local`, `inline-local`, `extract`, and `inline`.

Models the exact Ruby evaluation semantics:
- An optional `setup` expression runs before `begin`. If `setup` raises,
  neither `rescue` nor `else` runs.
- Inside `begin`, if `body` completes normally with a value, `rescue` is
  skipped and `else` runs (with `$!` unset / `none`).
- If `body` raises an exception of kind `k` with message `m`:
  - If `k` matches the `rescue` clause, `rescue` runs with `$! = some (k, m)`
    and `else` is skipped.
  - If `k` does not match, the exception propagates unchanged and both
    `rescue` and `else` are skipped.
- Moving a raising `setup` into `begin` causes an exception that previously
  propagated unrescued to be caught by `rescue`.
- Moving a `$!` read outside `rescue` (or inlining a `$!`-dependent expression
  across a `rescue` boundary) observes `none` instead of `some (k, m)`.
-/

namespace RescueElse

inductive ExcKind where
  | argument
  | key
  | runtime
  deriving DecidableEq, Repr

inductive Step where
  | ok (tag : String) (val : Int)
  | raise (kind : ExcKind) (msg : String) (tag : String)
  deriving DecidableEq, Repr

inductive Outcome where
  | ok (val : Int) (trace : List String)
  | raised (kind : ExcKind) (msg : String) (trace : List String)
  deriving DecidableEq, Repr

structure Block where
  setup : Step
  body : Step
  rescues : ExcKind
  rescueTag : String
  rescueReadsBang : Bool
  elseTag : String
  elseDelta : Int
  afterReadsBang : Bool
  deriving DecidableEq, Repr

def evalBlock (b : Block) : Outcome :=
  match b.setup with
  | .raise k m t => .raised k m [t]
  | .ok st sv =>
    match b.body with
    | .ok bt bv =>
      .ok (sv + bv + b.elseDelta) [st, bt, b.elseTag]
    | .raise k m bt =>
      if k = b.rescues then
        let bangTag := if b.rescueReadsBang then s!"bang:{m}" else "bang:none"
        let afterTag := if b.afterReadsBang then "after:none" else "after:ok"
        .ok sv [st, bt, b.rescueTag, bangTag, afterTag]
      else
        .raised k m [st, bt]

def normalBlock : Block :=
  { setup := .ok "setup" 10
    body := .ok "body" 5
    rescues := .argument
    rescueTag := "rescue"
    rescueReadsBang := true
    elseTag := "else"
    elseDelta := 1
    afterReadsBang := false }

def rescuedBlock : Block :=
  { setup := .ok "setup" 10
    body := .raise .argument "bad_arg" "body"
    rescues := .argument
    rescueTag := "rescue"
    rescueReadsBang := true
    elseTag := "else"
    elseDelta := 1
    afterReadsBang := false }

def unrescuedBlock : Block :=
  { setup := .ok "setup" 10
    body := .raise .key "missing_key" "body"
    rescues := .argument
    rescueTag := "rescue"
    rescueReadsBang := true
    elseTag := "else"
    elseDelta := 1
    afterReadsBang := false }

theorem normal_runs_else :
    evalBlock normalBlock = .ok 16 ["setup", "body", "else"] := by
  rfl

theorem rescued_skips_else_and_binds_error :
    evalBlock rescuedBlock = .ok 10 ["setup", "body", "rescue", "bang:bad_arg", "after:ok"] := by
  rfl

theorem unrescued_propagates :
    evalBlock unrescuedBlock = .raised .key "missing_key" ["setup", "body"] := by
  rfl

/-- Forced bad edit 1: a raising setup previously propagated unrescued; moving it
    inside `begin` causes `rescue ArgumentError` to catch it instead. -/
def raisingSetupBefore : Block :=
  { setup := .raise .argument "setup_boom" "setup"
    body := .ok "body" 5
    rescues := .argument
    rescueTag := "rescue"
    rescueReadsBang := true
    elseTag := "else"
    elseDelta := 1
    afterReadsBang := false }

def raisingSetupMovedIntoBegin : Block :=
  { setup := .ok "setup_noop" 0
    body := .raise .argument "setup_boom" "setup"
    rescues := .argument
    rescueTag := "rescue"
    rescueReadsBang := true
    elseTag := "else"
    elseDelta := 1
    afterReadsBang := false }

theorem moving_raising_setup_into_begin_breaks :
    evalBlock raisingSetupBefore ≠ evalBlock raisingSetupMovedIntoBegin := by
  decide

/-- Forced bad edit 2: moving a `$!` read out of `rescue` observes `none`
    instead of the rescued exception message. -/
def dollarBangInlinedOut : Block :=
  { rescuedBlock with rescueReadsBang := false, afterReadsBang := true }

theorem inlining_across_rescue_changes_dollar_bang :
    evalBlock rescuedBlock ≠ evalBlock dollarBangInlinedOut := by
  decide

/-- Observation certificate checked for every concrete replay. -/
structure Observation where
  before : Block
  after : Block
  expected : Option Outcome
  deriving DecidableEq, Repr

def check (obs : Observation) : Bool :=
  match obs.expected with
  | none => false
  | some exp =>
    evalBlock obs.before == exp && evalBlock obs.after == exp

theorem preserved (obs : Observation) (h : check obs = true) :
    evalBlock obs.before = evalBlock obs.after := by
  unfold check at h
  cases hExp : obs.expected with
  | none =>
    simp [hExp] at h
  | some exp =>
    simp [hExp, Bool.and_eq_true, beq_iff_eq] at h
    exact h.1.trans h.2.symm

theorem missing_rejected (b a : Block) :
    check { before := b, after := a, expected := none } = false := by
  rfl

theorem fabricated_rejected (obs : Observation) (exp : Outcome)
    (hExp : obs.expected = some exp) (hBad : evalBlock obs.after ≠ exp) :
    check obs = false := by
  unfold check
  rw [hExp]
  simp only [Bool.and_eq_false_iff, beq_eq_false_iff_ne]
  exact Or.inr hBad

end RescueElse
