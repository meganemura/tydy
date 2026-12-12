/-!
For a bound, default or module self type built from nested unary applications, e.g.
Array[Box[Tea]], each natural number addresses one type constructor.
An empty list indicates that the declaration omits this position.
-/
namespace ParameterSites

inductive Role where
  | upper | lower | fallback | selfType

structure Row where
  upper : List String
  lower : List String
  fallback : List String
  selfType : List String
deriving DecidableEq

def read (p : Row) : Role → List String
  | .upper => p.upper
  | .lower => p.lower
  | .fallback => p.fallback
  | .selfType => p.selfType

def applyName (f : String → String) (p : Row) : Row :=
  ⟨p.upper.map f, p.lower.map f, p.fallback.map f, p.selfType.map f⟩

def check (f : String → String) (a b : List Row) :=
  decide (a.map (applyName f) = b)

/-- Keep the original index and the role separate. This prevents
    names moved between bounds from counting as a valid rewrite. -/
theorem check_iff (f : String → String) (a b : List Row) :
    check f a b = true ↔
    ∀ (i : Nat) (role : Role) (depth : Nat),
      (a[i]?.map fun p => (read p role)[depth]?.map f) =
      (b[i]?.map fun p => (read p role)[depth]?) := by
  simp only [check, decide_eq_true_eq]
  constructor
  · rintro rfl i role depth
    cases role <;> simp [applyName, read, Function.comp_def]
  · intro atSite
    apply List.ext_getElem?
    intro i
    rw [List.getElem?_map]
    specialize atSite i
    have h := atSite .upper 0
    cases ha : a[i]? <;> cases hb : b[i]? <;> simp [ha, hb] at h atSite ⊢
    rename_i p q
    cases q
    simp [applyName]
    exact ⟨List.ext_getElem? (fun d => by simpa [read] using atSite .upper d),
      List.ext_getElem? (fun d => by simpa [read] using atSite .lower d),
      List.ext_getElem? (fun d => by simpa [read] using atSite .fallback d),
      List.ext_getElem? (fun d => by simpa [read] using atSite .selfType d)⟩

end ParameterSites
