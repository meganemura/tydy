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

end LiteralSharing
