import Receiver

/-!
Extract the receiver of table[key] ||= rhs. The bracket calls retain
their original evaluation order. Only the receiver becomes a local.
-/
namespace IndexReceiver
open Receiver

abbrev Env (V : Type) := String → V

structure Edit where
  assigned : String
  used : String
  key : String
  target : Option String

def check (e : Edit) : Bool := decide (
  e.assigned = e.used ∧ e.key ≠ e.assigned ∧ e.target ≠ some e.assigned)

variable {V S E A : Type}
variable (m : Model V S E) (truthy : V → Bool) (rhs : S → Result S E V)

-- []= may raise or return an arbitrary value. The assignment itself
-- returns the right hand side on a successful write.
def update (table key : V) (s : S) : Result S E V :=
  step (m.send table "[]" [key] s) fun value t =>
    if truthy value then (.ok value, t)
    else step (rhs t) fun fresh u =>
      step (m.send table "[]=" [key, fresh] u) fun _ w => (.ok fresh, w)

def assign (target : Option String) (env : Env V) (value : V) : Env V :=
  match target with
  | none => env
  | some name => bind env name value

variable (e : Edit) (next : Env V → V → S → Result S E A)

/-- The continuation can see any local except the fresh temporary. -/
def Hidden : Prop :=
  ∀ (before after : Env V), (∀ name, name ≠ e.assigned → before name = after name) →
    ∀ v s, next before v s = next after v s

variable (receive : S → Result S E V) (env : Env V) (s : S)

def direct : Result S E A :=
  step (receive s) fun table t =>
    step (update m truthy rhs table (env e.key) t) fun v u =>
      next (assign e.target env v) v u

def saved : Result S E A :=
  step (receive s) fun table t =>
    let locals := bind env e.assigned table
    step (update m truthy rhs (locals e.used) (locals e.key) t) fun v u =>
      next (assign e.target locals v) v u

theorem preserves (checked : check e = true) (hidden : Hidden e next) :
    direct m truthy rhs e next receive env s = saved m truthy rhs e next receive env s := by
  obtain ⟨same, key, _⟩ := of_decide_eq_true checked
  unfold direct saved
  congr 1
  funext table t
  simp only [← same, Receiver.bind, if_neg key]
  congr 1
  funext v u
  apply hidden
  intro name visible
  cases e.target <;> simp [assign, Receiver.bind, visible]

theorem hit (table key : V) (s t : S) (old : V)
    (read : m.send table "[]" [key] s = (.ok old, t)) (present : truthy old = true) :
    update m truthy rhs table key s = (.ok old, t) := by
  simp [update, step, read, present]

theorem miss (table key : V) (s t u : S) (old fresh : V)
    (read : m.send table "[]" [key] s = (.ok old, t)) (absent : truthy old = false)
    (computed : rhs t = (.ok fresh, u)) :
    update m truthy rhs table key s =
    step (m.send table "[]=" [key, fresh] u) (fun _ w => (.ok fresh, w)) := by
  simp [update, step, read, absent, computed]

end IndexReceiver
