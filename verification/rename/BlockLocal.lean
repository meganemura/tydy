/-!
One name across lexical scopes, indexed by the depth of its Ruby
binding. Zero is the fresh block or lambda local. Depth k+1 denotes
an enclosing binding. Parsing and freshness are separate premises.
-/
namespace BlockLocal

structure Binding where
  writeDepth : Nat
  readDepth : Nat

def check (b : Binding) : Bool := decide (b.writeDepth = 0 ∧ b.readDepth = 0)

def store {V : Type} (b : Binding) (env : Nat → V) (value : V) (depth : Nat) : V :=
  if depth = b.writeDepth then value else env depth

/-- A skipped argument still has a preceding assignment. Enclosing
    bindings must survive even when there is no read in the block. -/
def Valid (b : Binding) : Prop :=
  ∀ (V : Type) (env : Nat → V) (value : V) (used : Bool),
    (used = true → store b env value b.readDepth = value) ∧
    ∀ k, store b env value (k + 1) = env (k + 1)

theorem check_iff (b : Binding) : check b = true ↔ Valid b := by
  constructor
  · intro accepted
    obtain ⟨write, read⟩ := of_decide_eq_true accepted
    intro V env value used
    simp [store, write, read]
  · intro valid
    have read := (valid Bool (fun _ => false) true true).1 rfl
    have outer := (valid Bool (fun _ => false) true false).2
    cases h : b.writeDepth with
    | zero => simpa [check, store, h] using read
    | succ k => simp [store, h] at outer

/-- A specific outer read distinguishes a captured write exactly when
    that binding had a different value before the assignment. -/
theorem changed {V : Type} (b : Binding) (env : Nat → V) (value : V) (k : Nat) :
    store b env value (k + 1) ≠ env (k + 1) ↔
      b.writeDepth = k + 1 ∧ value ≠ env (k + 1) := by
  by_cases same : b.writeDepth = k + 1 <;> simp [store, same, Ne.symm]

end BlockLocal
