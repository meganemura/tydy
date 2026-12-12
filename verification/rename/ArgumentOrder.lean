import Receiver

/-! Argument evaluation, including the state left by an exception. -/
namespace ArgumentOrder

open Receiver

abbrev Action (V S E : Type) := S → Result S E V
variable {V S E R : Type}

/-- Run the two arguments in source order, then continue with named values. -/
def pair (a b : Action V S E) (s : S) (k : V → V → S → Result S E R) :=
  step (a s) fun x t => step (b t) fun y u => k x y u

/-- Swapping the signature restores the names but does not restore the order. -/
def swapped (a b : Action V S E) (s : S) (k : V → V → S → Result S E R) :=
  pair b a s fun y x => k x y

def capture (x y : V) (s : S) : Result S E (V × V) := (.ok (x, y), s)

/-- Matching both bindings and final state (or exception and its state) is
    necessary and sufficient for preservation under every continuation. -/
theorem swap_iff (a b : Action V S E) (s : S) :
    (∀ (T : Type) (k : V → V → S → Result S E T), pair a b s k = swapped a b s k) ↔
    pair a b s capture = swapped a b s capture := by
  constructor
  · exact fun h => h _ capture
  intro h T k
  let resume := fun out : Result S E (V × V) => step out (fun xy => k xy.1 xy.2)
  have bind (p q : Action V S E) (names : V → V → V × V) :
      pair p q s (fun x y => k (names x y).1 (names x y).2) =
      resume (pair p q s (fun x y t => (.ok (names x y), t))) := by
    cases hp : p s with
    | mk r t =>
      cases hq : q t with
      | mk r' u => cases r <;> cases r' <;> simp [pair, resume, hp, step, hq]
  exact (bind a b Prod.mk).trans ((congrArg resume h).trans (bind b a (fun y x => (x, y))).symm)

/-- An argument returning the same value without effects can cross even an
    argument that raises, provided it succeeds in every state. -/
theorem swap_fixed (a b : Action V S E) (s : S) (k : V → V → S → Result S E R)
    (v : V) (fixed : ∀ t, b t = (.ok v, t)) :
    pair a b s k = swapped a b s k := by
  simp [pair, swapped, step, fixed]

theorem drop_fixed (a b : Action V S E) (s : S) (k : V → S → Result S E R)
    (v : V) (fixed : ∀ t, b t = (.ok v, t)) :
    pair a b s (fun x _ => k x) = step (a s) k := by
  simp [pair, step, fixed]

-- Each path logs its parent call. Looking up NAME on Tea succeeds silently.
abbrev Trace := List String
inductive Failure where | argumentError

def left : Action String Trace Failure := fun s => (.ok "tea", s ++ ["left"])
def right (raises : Bool) : Action String Trace Failure := fun s =>
  (if raises then .error .argumentError else .ok "tea", s ++ ["right"])

def first (x : String) (s : Trace) : Result Trace Failure String := (.ok x, s)
def keep (x _ : String) := first x
def twice (x _ : String) := first (x ++ x)

theorem reorder (s : Trace) :
    pair left (right false) s keep = (.ok "tea", s ++ ["left", "right"]) ∧
    swapped left (right false) s keep = (.ok "tea", s ++ ["right", "left"]) := by
  simp [pair, swapped, left, right, step, keep, first]

theorem reorder_and_drop_exception (s : Trace) :
    pair left (right true) s keep = (.error .argumentError, s ++ ["left", "right"]) ∧
    swapped left (right true) s keep = (.error .argumentError, s ++ ["right"]) ∧
    step (left s) first = (.ok "tea", s ++ ["left"]) := by
  simp [pair, swapped, left, right, step, first]

theorem inline_twice (s : Trace) :
    pair left (right false) s twice = (.ok "teatea", s ++ ["left", "right"]) ∧
    pair left left s (fun x y => first (x ++ y)) = (.ok "teatea", s ++ ["left", "left"]) := by
  simp [pair, left, right, step, twice, first]

end ArgumentOrder
