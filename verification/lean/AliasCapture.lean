/-!
A lexical search visits a sequence of scopes from innermost to
outermost. Retain both the path at which search first succeeds
and the normalized class, even when two paths denote the same class.
-/
namespace AliasCapture

structure Binding where
  path : String
  target : String
deriving DecidableEq

def first : List (Option String) → Option String
  | [] => none
  | none :: rest => first rest
  | some p :: _ => some p

def read (normalize : String → String) (scopes : List (Option String)) :=
  (first scopes).map fun p => Binding.mk p (normalize p)

def check (f : String → String) (a b : Binding) : Bool :=
  decide (a.path = b.path ∧ f a.target = b.target)

theorem first_append (near far : List (Option String)) :
    first (near ++ far) = (first near).or (first far) := by
  induction near with
  | nil => simp [first]
  | cons h t ih => cases h <;> simp [first, ih]

/-- Inserting a fresh binding captures a reference exactly when no
    earlier scope provides it. This holds even when normalization maps
    the new binding and the old one to the very same class. -/
theorem capture_iff (near far : List (Option String)) (old fresh : String)
    (original : first (near ++ far) = some old) (different : old ≠ fresh)
    (normalize : String → String) :
    read normalize (near ++ some fresh :: far) ≠ some ⟨old, normalize old⟩ ↔
      first near = none := by
  rw [first_append] at original
  unfold read
  rw [first_append]
  cases h : first near <;> simp [h, first, Ne.symm different] at original ⊢
  subst_vars
  simp

/-- An absolute path bypasses all intervening scopes. Only the
    expected normalized target still needs to be checked. -/
theorem qualified (f before after : String → String) (name : String) :
    check f ⟨name, before name⟩ ⟨name, after name⟩ = true ↔
      f (before name) = after name := by
  simp [check]

end AliasCapture
