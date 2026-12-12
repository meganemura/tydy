/-!
Each key identifies a method, a parameter or result, and its
surrounding type constructors. Only the union at that site is
compared. Its branches can be interpreted by any predicate.
-/
namespace AliasUnion

structure Site where
  key : String
  choices : List String
deriving DecidableEq

def expand (name : String) (members : List String) (s : Site) :=
  { s with choices := s.choices.flatMap fun t => if t = name then members else [t] }

def check (name : String) (members : List String) (a b : List Site) :=
  decide (a.map (expand name members) = b)

def permits (sites : List Site) (key : String) (accepts : String → Prop) :=
  ∃ site ∈ sites, site.key = key ∧ ∃ t ∈ site.choices, accepts t

/-- Replacing an alias by all its branches at the same position
    preserves the accepted values for arbitrary nominal types. -/
theorem preserves (name : String) (members : List String) (a b : List Site)
    (ok : check name members a b = true) (key : String) (accepts : String → Prop) :
    permits a key (fun t => if t = name then ∃ m ∈ members, accepts m else accepts t)
      ↔ permits b key accepts := by
  simp only [check, decide_eq_true_eq] at ok
  subst b
  constructor
  · rintro ⟨s,hs,hkey,t,ht,h⟩
    refine ⟨expand name members s, List.mem_map.mpr ⟨s,hs,rfl⟩,hkey,?_⟩
    split at h
    · obtain ⟨v,hv,acc⟩ := h
      exact ⟨v, List.mem_flatMap.mpr ⟨t,ht,by simp [*]⟩,acc⟩
    · exact ⟨t, List.mem_flatMap.mpr ⟨t,ht,by simp [*]⟩,h⟩
  · rintro ⟨out,ho,hkey,v,hv,acc⟩
    obtain ⟨s,hs,rfl⟩ := List.mem_map.mp ho
    simp only [expand, List.mem_flatMap] at hv
    obtain ⟨t,ht,m⟩ := hv
    refine ⟨s,hs,hkey,t,ht,?_⟩
    by_cases h : t = name <;> simp [h] at m ⊢
    · exact ⟨v,m,acc⟩
    · exact m ▸ acc

end AliasUnion
