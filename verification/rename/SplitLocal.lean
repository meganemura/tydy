/-!
A method with one argument, assignments, conditional calls and local returns.
Calls on a receiver chain take zero arguments or one literal argument.
-/
namespace SplitLocal

inductive Argument where
  | none
  | int (n : Int)
  | str (s : String)
  deriving DecidableEq

structure Call where
  name : String
  arg : Argument
  deriving DecidableEq

-- Each expression starts at a local binding. [] is a local copy.
inductive Code where
  | done (src : String) (calls : List Call)
  | assign (dst src : String) (calls : List Call) (rest : Code)
  | perform (src : String) (calls : List Call) (rest : Code)
  | branch (src : String) (calls : List Call) (yes no : Code)

/-- The most recent assignment is at slot zero. Missing names are invalid. -/
def slot (name : String) : List String → Option Nat
  | [] => none
  | h :: t => if name = h then some 0 else (slot name t).map Nat.succ

def sameRead (xs ys : List String) (x y : String) : Bool :=
  match slot x xs with
  | none => false
  | some i => decide (slot y ys = some i)

/-- Compare the definitions reaching each read, then push the new binder.
    A right-hand side reads from the environment before the assignment. -/
def check (xs ys : List String) : Code → Code → Bool
  | .done x op, .done y op' => sameRead xs ys x y && decide (op = op')
  | .assign d x op p, .assign e y op' q =>
    sameRead xs ys x y && decide (op = op') && check (d :: xs) (e :: ys) p q
  | .perform x op p, .perform y op' q =>
    sameRead xs ys x y && decide (op = op') && check xs ys p q
  | .branch x op t f, .branch y op' u g =>
    sameRead xs ys x y && decide (op = op') && check xs ys t u && check xs ys f g
  | _, _ => false

variable {V S E : Type}

-- The state may include a heap or event log. A call may fail after modifying it.
abbrev Send (V S E : Type) := Call → V → S → Except E V × S

/-- Each successive send consumes both the result and the state of the last one. -/
def eval (send : Send V S E) (v : V) (s : S) : List Call → Except E V × S
  | [] => (.ok v, s)
  | call :: calls =>
    match send call v s with
    | (.error e, s') => (.error e, s')
    | (.ok w, s') => eval send w s' calls

theorem eval_pair (send : Send V S E) (v w : V) (s s' : S) (first second : Call)
    (h : send first v s = (.ok w, s')) :
    eval send v s [first, second] = send second w s' := by
  simp only [eval, h]
  cases send second w s' with
  | mk result _ => cases result <;> rfl

theorem eval_error (send : Send V S E) (v : V) (e : E) (s s' : S) (call : Call)
    (rest : List Call) (h : send call v s = (.error e, s')) :
    eval send v s (call :: rest) = (.error e, s') := by
  simp [eval, h]

/-- A failed local lookup is distinct from an exception in a call. -/
def run (send : Send V S E) (truthy : V → Bool) (env : List (String × V)) (s : S) :
    Code → Option (Except E V × S)
  | .done x calls => (env.lookup x).map fun v => eval send v s calls
  | .assign dst src op rest => do
    let v ← env.lookup src
    match eval send v s op with
    | (.error e, s') => some (.error e, s')
    | (.ok w, s') => run send truthy ((dst, w) :: env) s' rest
  | .perform src calls rest => do
    let v ← env.lookup src
    match eval send v s calls with
    | (.error e, s') => some (.error e, s')
    | (.ok _, s') => run send truthy env s' rest
  | .branch src calls yes no => do
    let v ← env.lookup src
    match eval send v s calls with
    | (.error e, s') => some (.error e, s')
    | (.ok w, s') => if truthy w then run send truthy env s' yes else run send truthy env s' no

/-- Discarding a call's result does not discard the updated state. -/
theorem perform_success (send : Send V S E) (truthy : V → Bool) (env : List (String × V))
    (s : S) (src : String) (calls : List Call) (rest : Code) (v w : V) (s' : S)
    (found : env.lookup src = some v) (returned : eval send v s calls = (.ok w, s')) :
    run send truthy env s (.perform src calls rest) = run send truthy env s' rest := by
  simp [run, found, returned]

theorem perform_error (send : Send V S E) (truthy : V → Bool) (env : List (String × V))
    (s : S) (src : String) (calls : List Call) (rest : Code) (v : V) (e : E) (s' : S)
    (found : env.lookup src = some v) (failed : eval send v s calls = (.error e, s')) :
    run send truthy env s (.perform src calls rest) = some (.error e, s') := by
  simp [run, found, failed]

/-- The continuation sees the predicate's new state on either path. -/
theorem branch_success (send : Send V S E) (truthy : V → Bool) (env : List (String × V))
    (s : S) (src : String) (calls : List Call) (yes no : Code) (v w : V) (s' : S)
    (found : env.lookup src = some v) (returned : eval send v s calls = (.ok w, s')) :
    run send truthy env s (.branch src calls yes no) =
      run send truthy env s' (if truthy w then yes else no) := by
  cases h : truthy w <;> simp [run, found, returned, h]

/-- A throwing predicate prevents both continuations, preserving prior effects. -/
theorem branch_error (send : Send V S E) (truthy : V → Bool) (env : List (String × V))
    (s : S) (src : String) (calls : List Call) (yes no : Code) (v : V) (e : E) (s' : S)
    (found : env.lookup src = some v) (failed : eval send v s calls = (.error e, s')) :
    run send truthy env s (.branch src calls yes no) = some (.error e, s') := by
  simp [run, found, failed]

private theorem by_slot (env : List (String × V)) (x : String) :
    env.lookup x = (slot x (env.map Prod.fst)).bind (fun i => (env.map Prod.snd)[i]?) := by
  induction env with
  | nil => rfl
  | cons hd tl ih =>
    obtain ⟨y, v⟩ := hd
    by_cases h : x = y
    · subst y
      simp [slot, List.lookup]
    · simp only [List.map_cons, slot, if_neg h]
      cases hs : slot x (tl.map Prod.fst) <;> simp [List.lookup, beq_eq_false_iff_ne.mpr h, ih, hs]

private theorem same_lookup (a b : List (String × V)) (x y : String)
    (values : a.map Prod.snd = b.map Prod.snd)
    (ok : sameRead (a.map Prod.fst) (b.map Prod.fst) x y = true) :
    a.lookup x = b.lookup y := by
  rw [by_slot, by_slot, values]
  unfold sameRead at ok
  split at ok
  · contradiction
  · rename_i i h
    rw [h, of_decide_eq_true ok]

theorem preserves (send : Send V S E) (truthy : V → Bool) (p q : Code) (a b : List (String × V)) (s : S)
    (values : a.map Prod.snd = b.map Prod.snd)
    (ok : check (a.map Prod.fst) (b.map Prod.fst) p q = true) :
    run send truthy a s p = run send truthy b s q := by
  induction p generalizing q a b s with
  | done x op =>
    cases q with
    | done y op' =>
      simp only [check, Bool.and_eq_true, decide_eq_true_eq] at ok
      obtain ⟨reads, rfl⟩ := ok
      simp only [run, same_lookup a b x y values reads]
    | assign | branch | perform => contradiction
  | assign d x op p ih =>
    cases q with
    | done | branch | perform => contradiction
    | assign e y op' q =>
      simp only [check, Bool.and_eq_true, decide_eq_true_eq] at ok
      obtain ⟨⟨reads, rfl⟩, rest⟩ := ok
      simp only [run, same_lookup a b x y values reads]
      cases b.lookup y with
      | none => rfl
      | some v =>
        simp only [Option.bind_eq_bind, Option.bind_some]
        cases eval send v s op with
        | mk result s' =>
          cases result with
          | error => rfl
          | ok w => exact ih q _ _ s' (by simp [values]) rest
  | perform x op p ih =>
    cases q with
    | done | assign | branch => contradiction
    | perform y op' q =>
      simp only [check, Bool.and_eq_true, decide_eq_true_eq] at ok
      obtain ⟨⟨reads, rfl⟩, rest⟩ := ok
      simp only [run, same_lookup a b x y values reads, ih q a b _ values rest]
  | branch x calls t f yes no =>
    cases q with
    | assign | done | perform => contradiction
    | branch y calls' u g =>
      simp only [check, Bool.and_eq_true, decide_eq_true_eq] at ok
      obtain ⟨⟨⟨reads, rfl⟩, ht⟩, hf⟩ := ok
      simp only [run, same_lookup a b x y values reads,
        yes u a b _ values ht, no g a b _ values hf]

private theorem slot_exists (env : List (String × V)) (x : String) (i : Nat)
    (h : slot x (env.map Prod.fst) = some i) : ∃ v, env.lookup x = some v := by
  induction env generalizing i with
  | nil => contradiction
  | cons hd tl ih =>
    obtain ⟨y, v⟩ := hd
    by_cases eq : x = y
    · subst y
      exact ⟨v, by simp [List.lookup]⟩
    · simp only [List.map_cons, slot, if_neg eq] at h
      cases found : slot x (tl.map Prod.fst) with
      | none => simp [found] at h
      | some j =>
        obtain ⟨w, hw⟩ := ih j found
        exact ⟨w, by simp [List.lookup, beq_eq_false_iff_ne.mpr eq, hw]⟩

private theorem read_exists (env : List (String × V)) (ys : List String) (x y : String)
    (ok : sameRead (env.map Prod.fst) ys x y = true) : ∃ v, env.lookup x = some v := by
  unfold sameRead at ok
  split at ok
  · contradiction
  · exact slot_exists env x _ (by assumption)

theorem defined_run (send : Send V S E) (truthy : V → Bool) (p q : Code) (a : List (String × V)) (ys : List String) (s : S)
    (ok : check (a.map Prod.fst) ys p q = true) :
    ∃ outcome, run send truthy a s p = some outcome := by
  induction p generalizing q a ys s with
  | done x op =>
    cases q with
    | done y op' =>
      simp only [check, Bool.and_eq_true] at ok
      obtain ⟨v, hv⟩ := read_exists a ys x y ok.1
      simp [run, hv]
    | assign | branch | perform => contradiction
  | assign d x op p ih =>
    cases q with
    | done | branch | perform => contradiction
    | assign e y op' q =>
      simp only [check, Bool.and_eq_true] at ok
      obtain ⟨v, hv⟩ := read_exists a ys x y ok.1.1
      simp only [run, hv, Option.bind_eq_bind, Option.bind_some]
      cases eval send v s op with
      | mk result s' =>
        cases result with
        | error => exact ⟨_, rfl⟩
        | ok w => exact ih q ((d,w) :: a) (e :: ys) s' ok.2
  | perform x op p ih =>
    cases q with
    | done | assign | branch => contradiction
    | perform y op' q =>
      simp only [check, Bool.and_eq_true] at ok
      obtain ⟨v, hv⟩ := read_exists a ys x y ok.1.1
      simp only [run, hv, Option.bind_eq_bind, Option.bind_some]
      cases eval send v s op with
      | mk result s' =>
        cases result with
        | error => exact ⟨_, rfl⟩
        | ok w => exact ih q a ys s' ok.2
  | branch x calls t f yes no =>
    cases q with
    | assign | done | perform => contradiction
    | branch y calls' u g =>
      simp only [check, Bool.and_eq_true] at ok
      obtain ⟨v, hv⟩ := read_exists a ys x y ok.1.1.1
      simp only [run, hv, Option.bind_eq_bind, Option.bind_some]
      cases eval send v s calls with
      | mk result s' =>
        cases result with
        | error => exact ⟨_, rfl⟩
        | ok w =>
          cases h : truthy w
          · simpa only [h, Bool.false_eq_true, ↓reduceIte] using no g a ys s' ok.2
          · simpa only [h, ↓reduceIte] using yes u a ys s' ok.1.2

/-- A checked pair cannot agree merely because both lookups failed.
    The common outcome may include an exception and the state at that exit. -/
theorem validated (send : Send V S E) (truthy : V → Bool) (p q : Code) (param : String) (input : V) (s : S)
    (ok : check [param] [param] p q = true) :
    ∃ outcome, run send truthy [(param,input)] s p = some outcome ∧ run send truthy [(param,input)] s q = some outcome := by
  obtain ⟨r, hr⟩ := defined_run send truthy p q [(param,input)] [param] s ok
  exact ⟨r, hr, (preserves send truthy p q [(param,input)] [(param,input)] s rfl ok).symm.trans hr⟩

-- Two absent reads or changed calls must not pass as equal.
example : check ["text"] ["text"] (.done "unknown" []) (.done "unknown" []) = false := by decide
example : check ["text"] ["text"]
    (.assign "x" "text" [⟨"strip", .none⟩] (.done "x" []))
    (.assign "y" "text" [⟨"upcase", .none⟩] (.done "y" [])) = false := by decide

end SplitLocal
