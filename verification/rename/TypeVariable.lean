/-!
A bare type name can be a method parameter, a parameter of the
enclosing declaration, or a class. The caller supplies the class
that lexical lookup would find in the absence of type parameters.
-/
namespace TypeVariable

structure Scope where
  owner : List String
  method : List String
  isInstance : Bool

inductive Binding where
  | methodParam (name : String)
  | ownerParam (name : String)
  | className (path : String)
deriving DecidableEq

def resolve (s : Scope) (name path : String) (absolute : Bool) : Binding :=
  if absolute then .className path
  else if name ∈ s.method then .methodParam name
  else if s.isInstance && s.owner.contains name then .ownerParam name
  else .className path

def exposed (s : Scope) (name : String) :=
  (s.method ++ if s.isInstance then s.owner else []).contains name

/-- Exact criterion for a bare replacement to keep denoting a class. -/
theorem bare_iff (s : Scope) (name path : String) :
    resolve s name path false = .className path ↔ exposed s name = false := by
  simp [resolve, exposed]
  split <;> simp_all

/-- An already absolute reference remains absolute. Otherwise add the
    qualifier only where a method or visible owner parameter binds it. -/
theorem protect (s : Scope) (name path : String) (absolute : Bool) :
    resolve s name path (absolute || exposed s name) = .className path := by
  cases absolute <;> cases h : exposed s name
  · exact (bare_iff s name path).mpr h
  all_goals rfl

/-- Connect an observed spelling and binding to the universal rule. -/
theorem replay (s : Scope) (name path : String) (wasAbsolute nowAbsolute : Bool)
    (actual : Binding)
    (spelling : nowAbsolute = (wasAbsolute || exposed s name))
    (observed : resolve s name path nowAbsolute = actual) :
    resolve s name path nowAbsolute = actual ∧ actual = .className path := by
  refine ⟨observed, ?_⟩
  rw [← observed, spelling]
  exact protect s name path wasAbsolute

end TypeVariable
