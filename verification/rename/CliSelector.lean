import CliDiff
import Receiver

/-!
One immediate local in the guarded public_send. The model observes
return values, exceptions and final state, including the effects of
building the selector. A fresh local itself cannot be observed.
-/
namespace CliSelector
open Receiver CliDiff

inductive Form where
  | direct
  | saved (assigned used : String)

def Valid : Form → Prop
  | .direct => True
  | .saved assigned used =>
    assigned = used ∧ assigned ≠ "self" ∧ assigned ≠ "diff" ∧ assigned ≠ "format"

def send (key : Expr) : Expr :=
  .call (.read "self") "public_send" (.cons key (.cons (.read "diff") .nil))

def selector (format : String) : Expr := .atom (.str ("run_" ++ format))

variable {V S E : Type}

def observe (m : Model V S E) (env : String → V) (s : S) (format : String) : Form → Result S E V
  | .direct => eval m env s (send (selector format))
  | .saved assigned used => run m env assigned (selector format) (send (.read used)) s

theorem inline (m : Model V S E) (env : String → V) (s : S) (format : String)
    (form : Form) (valid : Valid form) :
    observe m env s format form = observe m env s format .direct := by
  cases form with
  | direct => rfl
  | saved assigned used =>
    obtain ⟨rfl, self, diff, _⟩ := valid
    obtain ⟨result, state, eq⟩ : ∃ v t, m.atom (.str ("run_" ++ format)) s = (v, t) :=
      ⟨_, _, rfl⟩
    cases result <;> simp [observe, run, selector, send, eval, arguments, step, eq,
      Receiver.bind, Ne.symm self, Ne.symm diff]

/-- Equality for both directions together with coverage of the checked
    route. Dispatch to a concrete endpoint still requires membership. -/
theorem roundtrip (p : CliDispatch.Plan) (r : Route) (accepted : checkRoute p r = true)
    (before after : Form) (left : Valid before) (right : Valid after)
    (m : Model V S E) (env : String → V) (s : S) (format : String) (hit : format ∈ r.formats) :
    candidates r format ≠ [] ∧
    observe m env s (selected r format) before = observe m env s format after := by
  obtain ⟨same, existsTarget, _⟩ := resolved p r accepted format hit
  rw [same]
  exact ⟨existsTarget, (inline m env s format before left).trans (inline m env s format after right).symm⟩

end CliSelector
