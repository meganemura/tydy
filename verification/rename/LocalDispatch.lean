import Receiver

/-!
An immutable reflective name has one reaching definition per execution.
Writes are ordered from the lookup site backwards. A guarded write may
be skipped. Branch choices are independent in this model.
-/
namespace LocalDispatch
open Receiver Receiver.Reflection

inductive Write (α : Type) where
  | set (value : α)
  | guarded (value : α)

variable {α : Type}

/-- None means the name must come from outside the analyzed fragment. -/
def read : List (Write α) → List Bool → Option α
  | [], _ => none
  | .set x :: _, _ => some x
  | .guarded x :: rest, bits =>
    if bits.headD false then some x else read rest bits.tail

def origins : List (Write α) → List (Option α)
  | [] => [none]
  | .set x :: _ => [some x]
  | .guarded x :: rest => some x :: origins rest

/-- Every possible origin has a witness path, and no path is omitted. -/
theorem origins_iff (history : List (Write α)) (value : Option α) :
    value ∈ origins history ↔ ∃ bits, read history bits = value := by
  induction history with
  | nil => simp [origins, read, eq_comm]
  | cons w rest ih =>
    cases w with
    | set x => simp [origins, read, eq_comm]
    | guarded x =>
      rw [origins, List.mem_cons, ih]
      constructor
      · rintro (rfl | ⟨bits, h⟩)
        · exact ⟨[true], rfl⟩
        · exact ⟨false :: bits, h⟩
      · rintro ⟨bits, h⟩
        rw [read] at h
        split at h
        · exact .inl h.symm
        · exact .inr ⟨_, h⟩

inductive Verdict where
  | unknown | changed | preserved
  deriving DecidableEq

def check (history : List (Write String)) (name : String) : Verdict :=
  let keys := origins history
  if none ∈ keys then .unknown
  else if some name ∈ keys then .changed
  else .preserved

theorem unknown_iff (history : List (Write String)) (name : String) :
    check history name = .unknown ↔ ∃ bits, read history bits = none := by
  rw [← origins_iff]
  dsimp only [check]
  split <;> simp_all <;> split <;> simp_all

theorem changed_iff (history : List (Write String)) (name : String) :
    check history name = .changed ↔
      (¬∃ bits, read history bits = none) ∧ ∃ bits, read history bits = some name := by
  rw [← origins_iff, ← origins_iff]
  dsimp only [check]
  split <;> simp_all <;> split <;> simp_all

theorem preserved_iff (history : List (Write String)) (own inherited : Methods)
    (name : String) (op : Access) (publicOnly : Bool)
    (fresh : own name = .absent) (free : inherited name = .absent) :
    check history name = .preserved ↔ ∀ bits, ∃ target,
      read history bits = some target ∧
      dispatch op publicOnly (lookup own inherited target true) =
      dispatch op publicOnly (lookup (bind own name .privateMethod) inherited target true) := by
  have eq := fun target => (dispatch_iff own inherited name target op publicOnly fresh free).1
  simp only [eq]
  have ok : check history name = .preserved ↔
      none ∉ origins history ∧ some name ∉ origins history := by
    dsimp only [check]
    split <;> simp_all <;> split <;> simp_all
  rw [ok, origins_iff, origins_iff]
  constructor
  · rintro ⟨defined, safe⟩ bits
    cases h : read history bits with
    | none => exact False.elim (defined ⟨_, h⟩)
    | some x => exact ⟨x, rfl, fun same => safe ⟨bits, same ▸ h⟩⟩
  · intro h
    constructor <;> rintro ⟨bits, bad⟩ <;>
      obtain ⟨x, hx, ne⟩ := h bits <;> simp_all

end LocalDispatch
