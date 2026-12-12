import ParameterSites

/-!
Replacing one non-generic alias by a named class. Each occurrence
in a unary application has the index, role and depth used by
ParameterSites. The meaning of other names must remain stable.
-/
namespace InlineBound

open ParameterSites

def expand (aliasName replacement name : String) :=
  if name = aliasName then replacement else name

theorem preserves (a b : List Row) (aliasName replacement : String)
    (before after : String → String)
    (target : before aliasName = after replacement)
    (others : ∀ name, name ≠ aliasName → before name = after name)
    (ok : check (expand aliasName replacement) a b = true)
    (i : Nat) (role : Role) (depth : Nat) :
    (a[i]?.map fun p => (read p role)[depth]?.map before) =
    (b[i]?.map fun p => (read p role)[depth]?.map after) := by
  have meaning : after ∘ expand aliasName replacement = before := by
    funext name
    by_cases h : name = aliasName
    · simp [h, expand, target]
    · simp [h, expand, others name h]
  have site := (check_iff _ _ _).mp ok i role depth
  cases ha : a[i]? <;> cases hb : b[i]? <;> simp [ha, hb] at site ⊢
  rw [← site, Option.map_map, meaning]

end InlineBound
