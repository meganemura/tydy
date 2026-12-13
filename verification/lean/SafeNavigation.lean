import Receiver

/-!
Moving a single computation across a safe-navigation guard.
The state can record effects. A continuation represents all remaining
calls, including any wrappers around the selected subexpression.
-/
namespace SafeNavigation
open Receiver
variable {V A S E B : Type}

def guarded (receiver : Option V) (s : S) (body : V → S → Result S E (Option B)) :
    Result S E (Option B) :=
  match receiver with
  | none => (.ok none, s)
  | some v => body v s

variable (receiver : Option V) (s : S) (probe : S → Result S E A)
         (rest : V → A → S → Result S E (Option B))

def argument : Result S E (Option B) :=
  guarded receiver s fun v t => step (probe t) (rest v)

def extracted : Result S E (Option B) :=
  step (probe s) fun value t => guarded receiver t fun v u => rest v value u

/-- The receiver is a pure, stable read. When nil skips this argument,
    evaluating it early must succeed and leave the state unchanged. -/
theorem argument_iff :
    argument receiver s probe rest = extracted receiver s probe rest ↔
    (receiver = none → ∃ value, probe s = (.ok value, s)) := by
  cases receiver with
  | some => simp [argument, extracted, guarded]
  | none =>
    obtain ⟨outcome, next, eq⟩ : ∃ v t, probe s = (v, t) := ⟨_, _, rfl⟩
    cases outcome <;> simp [argument, extracted, guarded, step, eq, eq_comm]

-- In general the extraction crosses the receiver computation as well.
variable (receive : S → Result S E (Option V))

def receiverFirst : Result S E (Option B) :=
  step (receive s) fun r t => argument r t probe rest

def argumentFirst : Result S E (Option B) :=
  step (probe s) fun value t =>
  step (receive t) fun r u => guarded r u fun v w => rest v value w

def capture (v : V) (a : A) (t : S) : Result S E (Option (V × A)) :=
  (.ok (some (v, a)), t)

private def resume (out : Result S E (Option (V × A))) : Result S E (Option B) :=
  step out fun pair t => guarded pair t fun p => rest p.1 p.2

private theorem resume_step {X : Type} (out : Result S E X)
    (k : X → S → Result S E (Option (V × A))) :
    resume rest (step out k) = step out fun x t => resume rest (k x t) := by
  obtain ⟨result, t⟩ := out
  cases result <;> rfl

private theorem resume_guarded (r : Option V) (t : S)
    (k : V → S → Result S E (Option (V × A))) :
    resume rest (guarded r t k) = guarded r t fun v u => resume rest (k v u) := by
  cases r <;> rfl

/-- A single continuation returning both values distinguishes every
    observable change to evaluation order. The result also distinguishes
    nil, an exception, or a different final state. -/
theorem order_iff :
    (∀ (B : Type) (k : V → A → S → Result S E (Option B)),
      receiverFirst s probe k receive = argumentFirst s probe k receive) ↔
    receiverFirst s probe capture receive = argumentFirst s probe capture receive := by
  constructor
  · exact fun all => all _ capture
  · intro same C k
    have resumed := congrArg (resume k) same
    simp only [receiverFirst, argumentFirst, argument, resume_step, resume_guarded] at resumed
    exact resumed

/-- A temporary for the receiver is evaluated before testing for nil
    in both forms. The fresh binding is invisible to the continuation. -/
theorem receiver_once (compute : S → Result S E (Option V))
    (body : V → S → Result S E (Option B)) (env : String → Option V)
    (assigned used : String) (same : assigned = used) :
    step (compute s) (fun value t => guarded value t body) =
    step (compute s) (fun value t => guarded (bind env assigned value used) t body) := by
  simp [Receiver.bind, same]

end SafeNavigation
