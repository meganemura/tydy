import LiteralSharing

/-!
One assignment relocates. The two clients start after loading, with the
same unrelated bindings and allocation index. Reads name resolved paths.
-/
namespace ConstantMove
open LiteralSharing

deriving instance DecidableEq for Literal

abbrev Store := String → Option Value

def bind (store : Store) (path : String) (lit : Literal) (next : Nat) : Store × Nat :=
  let (result, index) := read lit next
  (fun key => if key = path then result.toOption else store key, index)

def redirect (src dst path : String) := if path = src then dst else path

def check (src dst : String) (a b : Literal) (before after : List String) : Bool :=
  decide (src ≠ dst ∧ a = b ∧ dst ∉ before ∧ after = before.map (redirect src dst))

def observe (store : Store) (next : Nat) (path : String) (lit : Literal)
    (paths : List String) : List (Option Value) × Nat :=
  let (loaded, index) := bind store path lit next
  (paths.map loaded, index)

/-- A read of the new path before the move could acquire a binding.
    All other names, including aliases, retain their original results. -/
theorem validated {src dst : String} {a b : Literal} {before after : List String}
    (ok : check src dst a b before after = true) (store : Store) (next : Nat) :
    observe store next src a before = observe store next dst b after := by
  simp only [check, decide_eq_true_eq] at ok
  obtain ⟨_, rfl, fresh, rfl⟩ := ok
  unfold observe
  simp only [bind, List.map_map, Prod.mk.injEq, and_true]
  apply List.map_congr_left
  intro key mem
  have h : key ≠ dst := fun eq => fresh (eq ▸ mem)
  by_cases srcKey : key = src
  · simp [redirect, srcKey]
  · simp [redirect, srcKey, h]

/-- A changed literal is observable with just one read. No choice of
    initial allocation index hides a change of bytes, encoding or freezing. -/
theorem one_read_iff (store : Store) (next : Nat) (src dst : String) (a b : Literal) :
    observe store next src a [src] = observe store next dst b [dst] ↔ a = b := by
  constructor
  · intro h
    have same := congrArg (fun pair => pair.1.head?.join.map Prod.fst) h
    cases ha : a.frozen <;> cases hb : b.frozen <;>
      simpa [observe, bind, LiteralSharing.read, ha, hb, Except.toOption] using same
  · rintro rfl
    simp [observe, bind]

/-- Eager reads on one linear load path. Coordinates are in the
    original file. An insertion precedes a read at the same offset.
    An absent binding raises at the first early read. -/
def duringLoad (v : Value) (atPos : Nat) : List Nat → Except Nat (List Value)
  | [] => .ok []
  | pos :: rest =>
    if atPos ≤ pos then (duringLoad v atPos rest).map (v :: ·) else .error pos

theorem load_success (v : Value) (atPos : Nat) (reads : List Nat) :
    duringLoad v atPos reads = .ok (reads.map fun _ => v) ↔
      ∀ pos ∈ reads, atPos ≤ pos := by
  induction reads with
  | nil => simp [duringLoad]
  | cons pos rest ih =>
    by_cases h : atPos ≤ pos
    · simp [duringLoad, h]
      rw [← ih]
      cases duringLoad v atPos rest <;> simp [Except.map]
    · simp [duringLoad, h]

/-- Given successful original reads, the single-file position test
    characterizes preservation along this load path. -/
theorem move_load_iff (v : Value) (src dst : Nat) (reads : List Nat)
    (loaded : ∀ pos ∈ reads, src ≤ pos) :
    duringLoad v src reads = duringLoad v dst reads ↔
      reads.all (fun pos => decide (dst ≤ pos)) = true := by
  rw [(load_success _ _ _).mpr loaded, eq_comm, load_success]
  simp

end ConstantMove
