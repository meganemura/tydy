import Receiver

/-! A constant path may evaluate an expression before selecting its member. -/
namespace ConstantParent

open Receiver

variable {V S E : Type}

/-- Observe both adjacent reads and the state, including any exceptional exit. -/
def shared (get : S → Result S E V) (s : S) : Result S E (V × V) :=
  step (get s) fun x state => (.ok (x, x), state)

def repeated (get : S → Result S E V) (s : S) : Result S E (V × V) :=
  step (get s) fun x state => step (get state) fun y last => (.ok (x, y), last)

/-- After a successful first evaluation the second must return the same value
    without further changing the state. A failed first evaluation stops both. -/
theorem repeated_iff (get : S → Result S E V) (s : S) :
    repeated get s = shared get s ↔
      ∀ x state, get s = (.ok x, state) → get state = (.ok x, state) := by
  unfold repeated shared
  cases get s with
  | mk first state =>
    cases first with
    | error => simp [step]
    | ok x =>
      simp only [step]
      cases h : get state with
      | mk second last =>
        cases second <;> simp [h, eq_comm]

-- Abstract away string contents. Only provider and value append events.
abbrev Trace := List String

def model : Model Unit Trace Unit where
  atom := fun _ s => (.ok (), s)
  send := fun _ name _ s =>
    if name = "provider" ∨ name = "value" then (.ok (), s ++ [name]) else (.ok (), s)

def env : String → Unit := fun _ => ()
def path (parent : Expr) := Expr.call parent "::VALUE" .nil
def computed := path (.call (.read "self") "provider" .nil)
def fixed := path (.atom (.const "Product"))
def value := Expr.call (.read "self") "value" .nil
def add (a b : Expr) := Expr.call a "+" (.cons b .nil)

def once (e : Expr) := run model env "text" e (add (.read "text") (.read "text"))
def twice (e : Expr) (s : Trace) := eval model env s (add e e)
def assigned (e : Expr) := run model env "text" value (add e (.read "text"))
def moved (e : Expr) (s : Trace) := eval model env s (add e value)

theorem duplicate_parent (s : Trace) :
    once computed s = (.ok (), s ++ ["provider"]) ∧
    twice computed s = (.ok (), s ++ ["provider", "provider"]) ∧
    once computed s ≠ twice computed s := by
  simp [once, twice, computed, path, add, run, eval, arguments, step, model]

/-- Inline moves value to the right of the path. Extract reverses that move. -/
theorem reorder_parent (s : Trace) :
    assigned computed s = (.ok (), s ++ ["value", "provider"]) ∧
    moved computed s = (.ok (), s ++ ["provider", "value"]) ∧
    assigned computed s ≠ moved computed s := by
  simp [assigned, moved, value, computed, path, add, run, eval, arguments, step, model]

theorem static_controls (s : Trace) :
    once fixed s = twice fixed s ∧ assigned fixed s = moved fixed s := by
  exact ⟨rfl, rfl⟩

/-- A computed path is still safe at a single immediate receiver use. -/
theorem immediate (m : Model V S E) (locals : String → V) (s : S) :
    run m locals "text" computed (.call (.read "text") "upcase" .nil) s =
      eval m locals s (.call computed "upcase" .nil) :=
  validated m locals ["self"] "text" _ _ _ s (by decide)

end ConstantParent
