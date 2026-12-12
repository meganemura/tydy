import SafeNavigation

/-!
A loop tests its normalized predicate before each attempted iteration.
Fuel bounds predicate checks. Exhaustion is distinct from a normal exit.
The body result is discarded, as for ordinary Ruby while and until.
-/
namespace Modifier
open Receiver
variable {S E V A B : Type}

inductive Exit where
  | finished | limit
  deriving DecidableEq

def loop (test : S → Result S E Bool) (body : S → Result S E A) :
    Nat → S → Result S E Exit
  | 0, s => (.ok .limit, s)
  | n + 1, s =>
    step (test s) fun active t =>
      if active then step (body t) fun _ u => loop test body n u
      else (.ok .finished, t)

/-- A single branch tests once and keeps its body result. A temporary
    for this predicate cannot move the body out of the branch. -/
theorem predicate_once (test : S → Result S E Bool) (body : S → Result S E (Option A))
    (env : String → Bool) (tmp : String) (s : S) :
    step (test s) (fun active t => if active then body t else (.ok none, t)) =
    step (test s) (fun active t => if bind env tmp active tmp then body t else (.ok none, t)) := by
  simp [Receiver.bind]

theorem skipped_raise (test : S → Result S E Bool) (compute : S → Result S E V)
    (rest : V → S → Result S E (Option A)) (s t u : S) (e : E)
    (skip : test s = (.ok false, t)) (failed : compute s = (.error e, u)) :
    step (test s) (fun active q => if active then step (compute q) rest else (.ok none, q)) ≠
    step (compute s) (fun v q => step (test q) fun active r => if active then rest v r else (.ok none, r)) := by
  simp [skip, failed, step]

/-- Introducing the temporary inside the body evaluates the receiver
    once per visit. The continuation cannot inspect the fresh local. -/
theorem in_body (test : S → Result S E Bool) (compute : S → Result S E (Option V))
    (body : V → S → Result S E (Option B)) (env : String → Option V) (tmp : String) :
    loop test (fun s => step (compute s) fun v t => SafeNavigation.guarded v t body) =
    loop test (fun s => step (compute s) fun v t => SafeNavigation.guarded (bind env tmp v tmp) t body) := by
  exact congrArg (loop test) (funext fun s => SafeNavigation.receiver_once s compute body env tmp tmp rfl)

-- A concrete observation counts probe effects independently of the
-- remaining guard successes. Only this witness uses a fixed trip count.
abbrev Counts := Nat × Nat

def more (s : Counts) : Result Counts Empty Bool :=
  (.ok (decide (s.1 > 0)), (s.1 - 1, s.2))

def tick (s : Counts) : Result Counts Empty Unit := (.ok (), (s.1, s.2 + 1))

def reuse (s : Counts) : Result Counts Empty Unit := (.ok (), s)

theorem inside (n k : Nat) :
    loop more tick (n + 1) (n, k) = (.ok .finished, (0, k + n)) := by
  induction n generalizing k with
  | zero => rfl
  | succ n ih =>
    rw [loop]
    simp only [more, Nat.succ_pos, decide_true, step, if_true, tick, Nat.add_sub_cancel]
    exact (ih (k + 1)).trans (by congr 2; omega)

theorem outside (n k : Nat) :
    loop more reuse (n + 1) (n, k) = (.ok .finished, (0, k)) := by
  induction n with
  | zero => rfl
  | succ n ih =>
    rw [loop]
    simp only [more, Nat.succ_pos, decide_true, step, if_true, reuse, Nat.add_sub_cancel]
    exact ih

/-- Equality of counts for one iteration still leaves order open. -/
theorem hoist_iff (n k : Nat) :
    loop more tick (n + 1) (n, k) =
      step (tick (n, k)) (fun _ s => loop more reuse (n + 1) s) ↔ n = 1 := by
  simp [inside, step, tick, outside]

end Modifier
