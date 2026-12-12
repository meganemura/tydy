/-! Half-open byte ranges for a Ruby annotation edit and a literal. -/
namespace InlineComment

structure Span where
  start : Nat
  stop : Nat

def Inside (edit region : Span) : Prop :=
  region.start ≤ edit.start ∧ edit.start < edit.stop ∧ edit.stop ≤ region.stop

def Separate (a b : Span) : Prop :=
  a.stop ≤ b.start ∨ b.stop ≤ a.start

def check (comments edits : List Span) : Bool :=
  edits.all fun edit => comments.any fun span =>
    decide (span.start ≤ edit.start ∧ edit.start < edit.stop ∧ edit.stop ≤ span.stop)

theorem check_iff (comments edits : List Span) :
    check comments edits = true ↔ ∀ edit ∈ edits, ∃ c ∈ comments, Inside edit c := by
  simp [check, Inside]

theorem protects (comments edits : List Span) (literal : Span)
    (accepted : check comments edits = true)
    (disjoint : ∀ c ∈ comments, Separate c literal) :
    ∀ edit ∈ edits, Separate edit literal := by
  intro edit member
  obtain ⟨c, found, first, _, last⟩ := (check_iff ..).mp accepted edit member
  rcases disjoint c found with before | after
  · exact Or.inl (Nat.le_trans last before)
  · exact Or.inr (Nat.le_trans after first)

end InlineComment
