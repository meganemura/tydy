/-!
One bound in a method or constructor, with a fixed direction,
parameter list and number of surrounding Array applications.
The domains distinguish String, Integer and nested arrays.
-/
namespace ConstructorBound

inductive Atom where | string | integer | object
deriving DecidableEq

structure Domain where
  depth : Nat
  atom : Atom
deriving DecidableEq

def wrap (depth : Nat) (input : Domain) : Domain :=
  ⟨depth + input.depth, input.atom⟩

-- Arrays are invariant. All modeled domains are subtypes of Object.
def subtype (a b : Domain) : Prop := a = b ∨ b = ⟨0, .object⟩

inductive Direction where | upper | lower

def accepts (dir : Direction) (depth : Nat) (arg ref : Fin n) (input : Fin n → Domain) :=
  let bound := wrap depth (input ref)
  match dir with
  | .upper => subtype (input arg) bound
  | .lower => subtype bound (input arg)

/-- A changed origin can be observed by giving it Integer, the other
    origin String, and the constrained argument the matching wrapped
    String. The same argument separates both directions. -/
theorem same_iff (dir : Direction) (depth : Nat) (arg a b : Fin n)
    (ha : a ≠ arg) (hb : b ≠ arg) :
    (∀ input, accepts dir depth arg a input ↔ accepts dir depth arg b input) ↔
      a = b := by
  constructor
  · intro h
    by_cases diff : a = b
    · exact diff
    let input : Fin n → Domain := fun i =>
      if i = arg then ⟨depth, .string⟩
      else if i = b then ⟨0, .string⟩ else ⟨0, .integer⟩
    specialize h input
    cases dir <;> simp [accepts, input, ha, hb, diff, subtype, wrap] at h
  · rintro rfl input
    exact Iff.rfl

end ConstructorBound
