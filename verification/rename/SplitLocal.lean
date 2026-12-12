/-!
A method with one argument, assignments, conditional calls and local returns.
A right-hand side is a local or one zero-argument call on a local.
-/
namespace SplitLocal

inductive Op where
  | copy
  | send (name : String)
  deriving DecidableEq

inductive Code where
  | done (name : String)
  | assign (dst src : String) (op : Op) (rest : Code)
  | branch (src name : String) (yes no : Code)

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
  | .done x, .done y => sameRead xs ys x y
  | .assign d x op p, .assign e y op' q =>
    sameRead xs ys x y && decide (op = op') && check (d :: xs) (e :: ys) p q
  | .branch x name t f, .branch y name' u g =>
    sameRead xs ys x y && decide (name = name') && check xs ys t u && check xs ys f g
  | _, _ => false

variable {V S E : Type}

-- The state may include a heap or event log. A call may fail after modifying it.
abbrev Send (V S E : Type) := String → V → S → Except E V × S

def eval (send : Send V S E) (v : V) (s : S) : Op → Except E V × S
  | .copy => (.ok v, s)
  | .send name => send name v s

/-- A failed local lookup is distinct from an exception in a call. -/
def run (send : Send V S E) (truthy : V → Bool) (env : List (String × V)) (s : S) :
    Code → Option (Except E V × S)
  | .done x => (env.lookup x).map fun v => (.ok v, s)
  | .assign dst src op rest => do
    let v ← env.lookup src
    match eval send v s op with
    | (.error e, s') => some (.error e, s')
    | (.ok w, s') => run send truthy ((dst, w) :: env) s' rest
  | .branch src name yes no => do
    let v ← env.lookup src
    match send name v s with
    | (.error e, s') => some (.error e, s')
    | (.ok w, s') => if truthy w then run send truthy env s' yes else run send truthy env s' no

/-- The continuation sees the predicate's new state on either path. -/
theorem branch_success (send : Send V S E) (truthy : V → Bool) (env : List (String × V))
    (s : S) (src name : String) (yes no : Code) (v w : V) (s' : S)
    (found : env.lookup src = some v) (returned : send name v s = (.ok w, s')) :
    run send truthy env s (.branch src name yes no) =
      run send truthy env s' (if truthy w then yes else no) := by
  cases h : truthy w <;> simp [run, found, returned, h]

/-- A throwing predicate prevents both continuations, preserving prior effects. -/
theorem branch_error (send : Send V S E) (truthy : V → Bool) (env : List (String × V))
    (s : S) (src name : String) (yes no : Code) (v : V) (e : E) (s' : S)
    (found : env.lookup src = some v) (failed : send name v s = (.error e, s')) :
    run send truthy env s (.branch src name yes no) = some (.error e, s') := by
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
  | done x =>
    cases q with
    | done y => simp only [run, same_lookup a b x y values ok]
    | assign | branch => contradiction
  | assign d x op p ih =>
    cases q with
    | done | branch => contradiction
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
  | branch x name t f yes no =>
    cases q with
    | assign | done => contradiction
    | branch y name' u g =>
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
  | done x =>
    cases q with
    | done y =>
      obtain ⟨v, hv⟩ := read_exists a ys x y ok
      simp [run, hv]
    | assign | branch => contradiction
  | assign d x op p ih =>
    cases q with
    | done | branch => contradiction
    | assign e y op' q =>
      simp only [check, Bool.and_eq_true] at ok
      obtain ⟨v, hv⟩ := read_exists a ys x y ok.1.1
      simp only [run, hv, Option.bind_eq_bind, Option.bind_some]
      cases eval send v s op with
      | mk result s' =>
        cases result with
        | error => exact ⟨_, rfl⟩
        | ok w => exact ih q ((d,w) :: a) (e :: ys) s' ok.2
  | branch x name t f yes no =>
    cases q with
    | assign | done => contradiction
    | branch y name' u g =>
      simp only [check, Bool.and_eq_true] at ok
      obtain ⟨v, hv⟩ := read_exists a ys x y ok.1.1.1
      simp only [run, hv, Option.bind_eq_bind, Option.bind_some]
      cases send name v s with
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
example : check ["text"] ["text"] (.done "unknown") (.done "unknown") = false := by decide
example : check ["text"] ["text"]
    (.assign "x" "text" (.send "strip") (.done "x"))
    (.assign "y" "text" (.send "upcase") (.done "y")) = false := by decide

end SplitLocal
