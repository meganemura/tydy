import Receiver

/-! Compare a symbol proc and an expanded block after argument evaluation.
Assume ordinary Symbol#to_proc, positional yields, and the same dispatch
for an explicit send. The invoked method supplies all effects and failures. -/
namespace SymbolProc

open Receiver (Result step)

structure Send (V : Type) where
  receiver : V
  arguments : List V
  deriving DecidableEq

def symbolic {V : Type} : List V → Option (Send V)
  | [] => none
  | receiver :: rest => some ⟨receiver, rest⟩

def expanded {V : Type} (nilValue : V) (values : List V) : Option (Send V) :=
  some ⟨values.headD nilValue, []⟩

/-- The two forms agree on the send exactly when the yield supplies one
positional value. Zero yields have different receiver behavior. A second
value is forwarded only by the symbol proc. -/
theorem send_iff {V : Type} (nilValue : V) (values : List V) :
    symbolic values = expanded nilValue values ↔ values.length = 1 := by
  cases values with
  | nil => simp [symbolic, expanded]
  | cons value rest => cases rest <;> simp [symbolic, expanded]

/-- Installing a Ruby method alias copies the current visibility of its
source. Changing the source method later keeps the alias's visibility. -/
theorem alias_visibility_retained (visible : String → Bool) (source aliasName : String)
    (distinct : source ≠ aliasName) (publicNow : Bool) :
    Receiver.bind (Receiver.bind visible aliasName (visible source)) source publicNow aliasName =
      visible source := by
  simp [Receiver.bind, Ne.symm distinct]

variable {V S E A : Type}

/-- Evaluate the prepared sends in yield order. The state at the first
exception survives and no later send runs. -/
def run (plan : List V → Option (Send V)) (invoke : Send V → S → Result S E A)
    (missing : E) (s : S) : List (List V) → Result S E (List A)
  | [] => (.ok [], s)
  | values :: rest =>
    match plan values with
    | none => (.error missing, s)
    | some message =>
      step (invoke message s) fun value next =>
        step (run plan invoke missing next rest) fun tail final => (.ok (value :: tail), final)

/-- Identical sends preserve results and effects for every dispatcher,
initial state and number of yields, including failures in the middle. -/
theorem run_agrees (nilValue : V) (invoke : Send V → S → Result S E A) (missing : E)
    (yields : List (List V)) (arity : ∀ values ∈ yields, values.length = 1) (s : S) :
    run symbolic invoke missing s yields = run (expanded nilValue) invoke missing s yields := by
  induction yields generalizing s with
  | nil => rfl
  | cons values rest ih =>
    have first : symbolic values = expanded nilValue values :=
      (send_iff _ _).mpr (arity values (by simp))
    have more : ∀ values ∈ rest, values.length = 1 := fun args mem => arity args (by simp [mem])
    simp only [run, first]
    cases expanded nilValue values with
    | none => rfl
    | some message =>
      cases call : invoke message s with
      | mk outcome state => cases outcome <;> simp [call, step, ih more]

end SymbolProc
