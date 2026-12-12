import SplitLocal

/-! Inline a fresh local into the receiver of its sole, immediate read. -/
namespace InlineLocal

open SplitLocal

variable {V S E : Type}

/-- The second chain sees both the result and state of the first.
    An exception in the first chain prevents every call in the second. -/
theorem eval_append (send : Send V S E) (v : V) (s : S) (xs ys : List Call) :
    eval send v s (xs ++ ys) =
      match eval send v s xs with
      | (.error e, state) => (.error e, state)
      | (.ok w, state) => eval send w state ys := by
  induction xs generalizing v s with
  | nil => rfl
  | cons x xs ih =>
    simp only [List.cons_append, eval]
    cases send x v s with
    | mk result state =>
      cases result with
      | error => rfl
      | ok w => exact ih w state

def isInline (param : String) : Code → Code → Bool
  | .assign tmp src xs (.done receiver ys), .done target zs =>
    decide (tmp ≠ param ∧ src = param ∧ receiver = tmp ∧ target = param ∧ zs = xs ++ ys)
  | _, _ => false

theorem inline_eq (send : Send V S E) (truthy : V → Bool) (param : String)
    (v : V) (s : S) (p q : Code) (h : isInline param p q = true) :
    run send truthy [(param, v)] s p = run send truthy [(param, v)] s q := by
  unfold isInline at h
  split at h
  · rename_i tmp src xs receiver ys target zs
    obtain ⟨_, rfl, rfl, rfl, rfl⟩ := of_decide_eq_true h
    simp [run, List.lookup, eval_append]
    cases eval send v s xs with
    | mk result state => cases result <;> rfl
  · contradiction

/-- The preparation step must independently preserve every read and call. -/
def check (param : String) (original prepared after : Code) : Bool :=
  SplitLocal.check [param] [param] original prepared && isInline param prepared after

theorem validated (send : Send V S E) (truthy : V → Bool) (param : String)
    (v : V) (s : S) (original prepared after : Code)
    (ok : check param original prepared after = true) :
    ∃ outcome, run send truthy [(param, v)] s original = some outcome ∧
      run send truthy [(param, v)] s prepared = some outcome ∧
      run send truthy [(param, v)] s after = some outcome := by
  simp only [check, Bool.and_eq_true] at ok
  obtain ⟨same, inlined⟩ := ok
  obtain ⟨r, ho, hp⟩ := SplitLocal.validated send truthy original prepared param v s same
  exact ⟨r, ho, hp, (inline_eq send truthy param v s prepared after inlined).symm.trans hp⟩

end InlineLocal
