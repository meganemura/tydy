import BlockLocal
import SafeNavigation

/-!
Prepare a literal symbol before a safe send. Earlier work includes
the surrounding receiver and preceding arguments. It can raise or
change state but cannot observe or reassign a fresh local.
-/
namespace EarlySymbol
open Receiver SafeNavigation

variable {V R S E B A : Type}

def literal (value : V) (s : S) : Result S E V := (.ok value, s)

/-- A literal can move before arbitrary earlier work, including work
    that raises or returns a nil receiver. -/
theorem order (symbol : V) (s : S) (earlier : S → Result S E (Option R)) :
    ∀ (B : Type) (send : R → V → S → Result S E (Option B)),
      receiverFirst s (literal symbol) send earlier = argumentFirst s (literal symbol) send earlier := by
  apply (order_iff s (literal symbol) earlier).mpr
  obtain ⟨result, t, eq⟩ : ∃ v t, earlier s = (v, t) := ⟨_, _, rfl⟩
  cases result with
  | error => simp [receiverFirst, argumentFirst, literal, step, eq]
  | ok r => cases r <;> simp [receiverFirst, argumentFirst, literal, step, eq, argument, guarded]

/-- The outer call also receives nil on a skipped safe send. It can
    observe the result and effects, and all enclosing bindings survive. -/
theorem preserves (b : BlockLocal.Binding) (checked : BlockLocal.check b = true)
    (env : Nat → V) (symbol : V) (s : S) (earlier : S → Result S E (Option R))
    (send : R → V → S → Result S E (Option B)) (finish : Option B → S → Result S E A) :
    let locals := BlockLocal.store b env symbol
    (∀ k, locals (k + 1) = env (k + 1)) ∧
    step (receiverFirst s (literal symbol) send earlier) finish =
    step (argumentFirst s (literal (locals b.readDepth)) send earlier) finish := by
  obtain ⟨read, outer⟩ := (BlockLocal.check_iff b).mp checked V env symbol true
  refine ⟨outer, ?_⟩
  rw [read rfl, order symbol s earlier B send]

end EarlySymbol
