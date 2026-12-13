import RenameSites
import InlineBound

/-!
Inline a zero-parameter alias at the observed sites. Preserve every
direct import, including an unused one hidden by a later clause.
-/
namespace InlineImports
open ImportSites InlineBound

def checkExpansion (removed replacement : String) (a b : Snapshot) : Bool :=
  renamed (expand removed replacement) a b &&
    decide (a.imports = b.imports ∧ removed ∉ b.known)

/-- Expansion never needs a fresh destination. Other occurrences of
    the replacement can be present before the edit. -/
theorem preserves (removed replacement : String) (a b : Snapshot)
    (before after : String → String)
    (expanded : before removed = after replacement)
    (stable : ∀ name, name ≠ removed → before name = after name)
    (ok : checkExpansion removed replacement a b = true) :
    Valid a ∧ Valid b ∧ removed ∉ a.imports ∧
    ∀ site value, (∃ name, (site, name) ∈ a.sites ∧ before name = value) ↔
      ∃ name, (site, name) ∈ b.sites ∧ after name = value := by
  simp only [checkExpansion, Bool.and_eq_true, decide_eq_true_eq] at ok
  obtain ⟨va, vb, _, atSite⟩ := renamed_sites _ _ _ ok.1
  have law : ∀ name, before name = after (expand removed replacement name) := by
    intro name
    by_cases h : name = removed
    · simp [expand, h, expanded]
    · simp [expand, h, stable name h]
  refine ⟨va, vb, fun h => ok.2.2 (vb.2.1 removed (ok.2.1 ▸ h)), ?_⟩
  intro site value
  constructor
  · rintro ⟨name, found, rfl⟩
    exact ⟨_, (atSite _ _).mpr ⟨name, found, rfl⟩, (law _).symm⟩
  · rintro ⟨name, found, rfl⟩
    obtain ⟨old, prev, rfl⟩ := (atSite _ _).mp found
    exact ⟨old, prev, law old⟩

def agree (s : Snapshot) (left right : String) : Prop :=
  ∀ name, (left, name) ∈ s.sites ↔ (right, name) ∈ s.sites

/-- A handwritten and a generated site agreeing before a checked
    expansion still agree, even when distinct names merge. -/
theorem agreement (removed replacement : String) (a b : Snapshot)
    (ok : checkExpansion removed replacement a b = true)
    (left right : String) (same : agree a left right) : agree b left right := by
  have h := (Bool.and_eq_true_iff.mp ok).1
  obtain ⟨_, _, _, sites⟩ := renamed_sites _ _ _ h
  intro name
  rw [sites, sites]
  exact exists_congr fun original => and_congr (same original) Iff.rfl

end InlineImports
