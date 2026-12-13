import ConstantParent

/-!
Observe two returns of a String constant or of a literal.
Frozen strings are interned by their bytes and encoding in this model.
-/
namespace LiteralSharing

open Receiver ConstantParent

structure Literal where
  bytes : List UInt8
  encoding : String
  frozen : Bool
  deriving DecidableEq

-- Interned values share an identity. Mutable values also carry a fresh location.
abbrev Value := Literal × Option Nat

def read (literal : Literal) (next : Nat) : Result Nat Unit Value :=
  if literal.frozen then (.ok (literal, none), next)
  else (.ok (literal, some next), next + 1)

/-- Replacing a constant by two literal evaluations must preserve the
    descriptor as well as sharing. Compare from any initial allocation index. -/
theorem inline_iff (source destination : Literal) (next : Nat) :
    shared (read source) next = repeated (read destination) next ↔
      source = destination ∧ source.frozen = true := by
  obtain ⟨a, b, f⟩ := source
  obtain ⟨x, y, g⟩ := destination
  cases f <;> cases g <;> simp [shared, repeated, read, step]

theorem extract_iff (source destination : Literal) (next : Nat) :
    repeated (read source) next = shared (read destination) next ↔
      source = destination ∧ source.frozen = true := by
  rw [eq_comm, inline_iff]
  constructor <;> rintro ⟨rfl, h⟩ <;> exact ⟨rfl, h⟩

/-- Observe the identities seen by a method body at n dynamic parameter
    reads. The argument is evaluated once even when the body ignores it. -/
def parameter (lit : Literal) (n next : Nat) : List Value :=
  match (read lit next).1 with
  | .ok v => List.replicate n v
  | .error _ => []

/-- Substitution evaluates the literal afresh at each read. -/
def expanded (lit : Literal) : Nat → Nat → List Value
  | 0, _ => []
  | n + 1, next =>
    match read lit next with
    | (.ok v, later) => v :: expanded lit n later
    | (.error _, _) => []

/-- Compare the observed identities, ignoring unobserved allocations.
    A block may execute one syntactic read any number of times. -/
theorem argument_iff (lit : Literal) (n next : Nat) :
    parameter lit n next = expanded lit n next ↔ lit.frozen = true ∨ n ≤ 1 := by
  cases h : lit.frozen with
  | true =>
    simp only [true_or, iff_true]
    induction n with
    | zero => simp [parameter, expanded, read, h]
    | succ n ih =>
      simp [parameter, expanded, read, h, List.replicate_succ] at ih ⊢
      exact ih
  | false =>
    match n with
    | 0 | 1 | _ + 2 => simp [parameter, expanded, read, h, List.replicate_succ]

/-- Unlike an argument expanded at multiple reads, a literal written in
    the body is evaluated once per call both before and after inlining. -/
def bodyTrace {Site : Type} (literal : Site → Literal) : List Site → Nat → Result Nat Unit (List Value)
  | [], next => (.ok [], next)
  | site :: rest, next =>
    step (read (literal site) next) fun v index =>
      step (bodyTrace literal rest index) fun vs last => (.ok (v :: vs), last)

/-- Every sequence of callers preserves the returned objects and allocation
    state exactly when the literal descriptor agrees at every caller. -/
theorem body_iff {Site : Type} (before after : Site → Literal) (next : Nat) :
    (∀ calls, bodyTrace before calls next = bodyTrace after calls next) ↔
    ∀ site, before site = after site := by
  constructor
  · intro h site
    have one := h [site]
    cases a : (before site).frozen <;> cases b : (after site).frozen <;>
      simp [bodyTrace, read, a, b, step] at one <;> exact one
  · intro h
    rw [funext h]
    exact fun _ => rfl

end LiteralSharing
