/-!
Observe the documentation and annotations that the RBS parser attaches
to each instance method. An insertion can take the metadata intended for
the next method, or give the new reader a previously unattached comment.
-/
namespace ReaderMetadata

structure Member where
  name : String
  tags : List String
  deriving DecidableEq

def selected (name : String) (xs : List Member) := xs.filter fun m => m.name == name

def others (name : String) (xs : List Member) := xs.filter fun m => m.name != name

def check (name : String) (before after : List Member) : Bool :=
  decide (others name after = before ∧ selected name after = [⟨name, []⟩])

theorem selected_others (reader name : String) (xs : List Member) (different : name ≠ reader) :
    selected name (others reader xs) = selected name xs := by
  simp only [selected, others, List.filter_filter]
  apply List.filter_congr
  intro m _
  by_cases h : m.name = name <;> simp [h, different]

/-- Every original method retains its ordered metadata, even in the
    presence of other repeated names. -/
theorem unchanged (reader name : String) (before after : List Member)
    (ok : check reader before after = true) (different : name ≠ reader) :
    selected name after = selected name before := by
  obtain ⟨eq, _⟩ := of_decide_eq_true ok
  rw [← eq]
  exact (selected_others reader name after different).symm

def attach (pending : List String) : List Member → List Member
  | [] => []
  | m :: rest => { m with tags := pending ++ m.tags } :: rest

/-- Inserting a fresh member at any cut preserves the observations
    exactly when no metadata would attach to it at that cut. -/
theorem pending_iff (name : String) (prior rest : List Member) (pending : List String)
    (fresh : ∀ m ∈ prior ++ rest, m.name ≠ name) :
    check name (prior ++ attach pending rest) (prior ++ ⟨name, pending⟩ :: rest) = true ↔
      pending = [] := by
  have sep (xs : List Member) (h : ∀ m ∈ xs, m.name ≠ name) :
      selected name xs = [] ∧ others name xs = xs := by
    simpa [selected, others, List.filter_eq_nil_iff, List.filter_eq_self] using h
  simp only [List.forall_mem_append] at fresh
  have ⟨p, q⟩ := sep prior fresh.1
  have ⟨r, s⟩ := sep rest fresh.2
  unfold others selected at *
  simp only [check, decide_eq_true_eq, others, selected, List.filter_append, List.filter_cons,
    p, q, r, s]
  cases rest <;> simp +contextual [attach]

end ReaderMetadata
