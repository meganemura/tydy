import ImportSites

namespace ImportSites

/-- Apply the intended name change everywhere that a type is observed.
    The keys identify sites independently of the written type names. -/
def project (f : String → String) (s : Snapshot) : Snapshot where
  known := s.known.map f
  imports := s.imports.map f
  sites := s.sites.map fun (k, t) => (k, f t)

def renamed (f : String → String) (a b : Snapshot) :=
  check a a && check (project f a) b

/-- Every original site has its intended target, including sites whose
    targets did not change. Every new site has an original witness. -/
theorem renamed_sites (f : String → String) (a b : Snapshot)
    (ok : renamed f a b = true) :
    Valid a ∧ Valid b ∧ a.imports.map f = b.imports ∧
    ∀ site target, (site, target) ∈ b.sites ↔
      ∃ old, (site, old) ∈ a.sites ∧ f old = target := by
  obtain ⟨aa, ab⟩ := Bool.and_eq_true_iff.mp ok
  obtain ⟨_, vb, imports, both⟩ := (check_iff _ _).mp ab
  refine ⟨((check_iff a a).mp aa).1, vb, imports, ?_⟩
  intro site target
  rw [← both]
  simp [project]
  constructor
  · rintro ⟨_, t, mem, rfl, eq⟩
    exact ⟨t, mem, eq⟩
  · rintro ⟨t, mem, eq⟩
    exact ⟨site, t, mem, rfl, eq⟩

/-- For a single rename, new references to the destination can only
    come from the old name if the destination was originally fresh. -/
theorem no_capture (a b : Snapshot) (old dest : String) (fresh : dest ∉ a.known)
    (ok : renamed (fun name => if name = old then dest else name) a b = true)
    (site : String) : (site, dest) ∈ b.sites ↔ (site, old) ∈ a.sites := by
  obtain ⟨va, _, _, both⟩ := renamed_sites _ _ _ ok
  rw [both]
  constructor
  · rintro ⟨name, mem, eq⟩
    split at eq
    · exact ‹name = old› ▸ mem
    · exact False.elim (fresh (eq ▸ va.2.2 site name mem))
  · intro mem
    exact ⟨old, mem, by simp⟩

/-- The last direct import for a spelling determines its target. -/
def selected (imports : List (String × String)) (key : String) : Option String :=
  match imports with
  | [] => none
  | (spelling, target) :: rest =>
    (selected rest key).or (if spelling = key then some target else none)

def retarget (f : String → String) (imports : List (String × String)) :=
  imports.map fun (key, target) => (key, f target)

/-- Retargeting each direct import preserves which clause wins for every
    spelling, even when earlier clauses with the same key are shadowed. -/
theorem selected_retarget (f : String → String) (imports : List (String × String)) (key : String) :
    selected (retarget f imports) key = (selected imports key).map f := by
  induction imports with
  | nil => rfl
  | cons pair rest ih =>
    obtain ⟨spelling, target⟩ := pair
    simp only [retarget, List.map_cons, selected]
    change ((selected (retarget f rest) key).or _) = _
    rw [ih]
    cases selected rest key <;> by_cases h : spelling = key <;> simp [h, Option.or]

end ImportSites
