import CliConstructor

/-!
A successful computation in two isolated runs. Each Boolean identity
observation is relative to that process's original payload class.
-/
namespace CliPrefix
open Receiver CliConstructor

inductive Setup where
  | ordinary | singleton | prepended

inductive Owner where
  | string | hook
  deriving DecidableEq

def first : Setup → Bool → Owner
  | .ordinary, _ => .string
  | .singleton, copied => if copied then .string else .hook
  | .prepended, _ => .hook

structure Sample where
  copied : Bool
  owner : Owner
  name : String
  stable : Bool
  originalReceiver : Bool

/-- Both runs must report the same computation. Compare dispatch only
    after checking the received class against each evaluation order. -/
def check (setup : Setup) (a b : Sample) : Bool :=
  decide (a.copied = b.copied ∧ a.owner = first setup a.copied ∧ b.owner = a.owner ∧
    a.name = b.name ∧ a.stable = b.stable ∧ a.originalReceiver = true ∧ b.originalReceiver = b.stable)

variable (setup : Setup) (a b : Sample)

theorem receiver_iff (ok : check setup a b = true) :
    a.originalReceiver = b.originalReceiver ↔ a.stable = true := by
  obtain ⟨_, _, _, _, same, left, right⟩ := of_decide_eq_true ok
  rw [left, right, same, eq_comm]

/-- For any model matching this successful computation and its
    measured stability, the two observed receivers test the exact
    condition for agreement for all constructors at this state. -/
theorem criterion_iff {V S E : Type} (ok : check setup a b = true)
    (m : Model V S E) (env : String → V) (s t : S) (lookup : S → V)
    (pureRead : PureLookup m lookup) (value : V)
    (success : eval m env s compute = (.ok value, t))
    (matchesRun : lookup s = lookup t ↔ a.stable = true) :
    (∀ ctor, observe m env s ctor .direct =
      observe m env s ctor (.saved "absolute_name" "absolute_name")) ↔
      a.originalReceiver = b.originalReceiver := by
  rw [criterion m env s lookup pureRead _ (by simp), receiver_iff setup a b ok]
  simpa [Stable, success] using matchesRun

end CliPrefix
