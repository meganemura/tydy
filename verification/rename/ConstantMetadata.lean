import ReaderMetadata

/-!
Observe qualified declaration names and the ordered comment and
annotation strings supplied by the RBS parser. The moved declaration
can appear anywhere among the otherwise unchanged members.
-/
namespace ConstantMetadata
open ReaderMetadata

def check (src : String) (dst : Option String) (before after : List Member) : Bool :=
  decide ((selected src before).length = 1) &&
    match dst with
    | none => decide (after = others src before)
    | some name => decide (selected name before = [] ∧
        others name after = others src before ∧
        (selected name after).map Member.tags = (selected src before).map Member.tags)

/-- The association for every unaffected member survives a deletion or move. -/
theorem unchanged (src : String) (dst : Option String) (before after : List Member)
    (ok : check src dst before after = true) (name : String)
    (old : name ≠ src) (new : dst ≠ some name) :
    selected name after = selected name before := by
  rw [← selected_others src name before old]
  cases dst with
  | none =>
    simp [check] at ok
    rw [ok.2]
  | some target =>
    simp [check] at ok
    rw [← ok.2.2.1, selected_others target name after (fun h => new (congrArg some h.symm))]

theorem transferred (src dst : String) (before after : List Member)
    (ok : check src (some dst) before after = true) :
    selected dst before = [] ∧ (selected dst after).length = 1 ∧
    (selected dst after).map Member.tags = (selected src before).map Member.tags := by
  simp [check] at ok
  obtain ⟨one, fresh, _, tags⟩ := ok
  exact ⟨fresh, by simpa [one] using congrArg List.length tags, tags⟩

theorem removed (src : String) (dst : Option String) (before after : List Member)
    (ok : check src dst before after = true) : selected src after = [] := by
  have absent : selected src (others src before) = [] := by
    simp [selected, others, List.filter_filter, List.filter_eq_nil_iff]
  cases dst with
  | none =>
    simp [check] at ok
    rw [ok.2, absent]
  | some target =>
    simp [check] at ok
    have different : src ≠ target := by
      rintro rfl
      simp [ok.2.1] at ok
    rw [← selected_others target src after different, ok.2.2.1, absent]

end ConstantMetadata
