/-!
An observed return is a three-position tuple. Its middle position
is an array whose element type is a union. Its last position is a
union, and its first position is nominal. The names may denote any
sets of values, provided their interpretations stay fixed.
-/
namespace AliasTuple

structure Shape where
  first : String
  arrayMembers : List String
  lastMembers : List String
deriving DecidableEq

inductive Return where
  | tuple (shape : Shape)
  | named (name : String)
deriving DecidableEq

def permits {α : Type} (shape : Shape) (accepts : String → α → Prop)
    (values : α × List α × α) : Prop :=
  accepts shape.first values.1 ∧
  (∀ item ∈ values.2.1, ∃ name ∈ shape.arrayMembers, accepts name item) ∧
  ∃ name ∈ shape.lastMembers, accepts name values.2.2

def resolve (aliases : String → Option Shape) : Return → Option Shape
  | .tuple shape => some shape
  | .named name => aliases name

def acceptsReturn {α : Type} (aliases : String → Option Shape)
    (accepts : String → α → Prop) (values : α × List α × α) (result : Return) : Prop :=
  ∃ shape, resolve aliases result = some shape ∧ permits shape accepts values

def check (name : String) (binding : Shape) (before extracted after : Return) : Bool :=
  decide (before = .tuple binding ∧ extracted = .named name ∧ after = before)

theorem preserves {α : Type} (name : String) (binding : Shape) (before extracted after : Return)
    (ok : check name binding before extracted after = true)
    (accepts : String → α → Prop) (values : α × List α × α) :
    (acceptsReturn (fun _ => none) accepts values before ↔
      acceptsReturn (fun n => if n = name then some binding else none) accepts values extracted) ∧
    (acceptsReturn (fun _ => none) accepts values before ↔
      acceptsReturn (fun _ => none) accepts values after) := by
  simp only [check, decide_eq_true_eq] at ok
  rcases ok with ⟨rfl, rfl, rfl⟩
  simp [acceptsReturn, resolve]

end AliasTuple
