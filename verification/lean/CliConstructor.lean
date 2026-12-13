import CliSelector

/-!
Extracting the first keyword value moves its computation before the
constructor receiver. The receiver lookup is assumed pure. Its value
can still change when evaluating the keyword.
-/
namespace CliConstructor
open Receiver CliSelector

variable {V S E : Type}

def compute : Expr :=
  .call (.call (.atom (.const "TypeName")) "parse" (.cons (.read "type_name") .nil)) "absolute!" .nil

abbrev Constructor (V S E : Type) := V → List (String × V) → S → Result S E V

def keywords (env : String → V) (absolute : V) : List (String × V) :=
  [("type_name", absolute), ("library_options", env "library_options"),
   ("after_path", env "after_path"), ("before_path", env "before_path"), ("detail", env "detail")]

@[simp] def Fresh (name : String) : Prop :=
  name ∉ ["library_options", "after_path", "before_path", "detail", "type_name", "diff"]

def Valid : Form → Prop
  | .direct => True
  | .saved assigned used => assigned = used ∧ Fresh assigned

def observe (m : Model V S E) (env : String → V) (s : S) (ctor : Constructor V S E) : Form → Result S E V
  | .direct =>
    step (m.atom (.const "RBS::Diff") s) fun cls t =>
    step (eval m env t compute) fun value u =>
    ctor cls (keywords env value) u
  | .saved assigned used =>
    step (eval m env s compute) fun value t =>
    let locals := bind env assigned value
    step (m.atom (.const "RBS::Diff") t) fun cls u =>
    ctor cls (keywords locals (locals used)) u

variable (m : Model V S E) (env : String → V) (s : S) (lookup : S → V)

def PureLookup : Prop :=
  ∀ t, m.atom (.const "RBS::Diff") t = (.ok (lookup t), t)

/-- On an exceptional exit there is no constructor call. -/
def Stable : Prop :=
  ∀ value t, eval m env s compute = (.ok value, t) → lookup s = lookup t

/-- With pure lookup, stability on a successful computation is exactly
    what is required for preservation for every constructor. -/
theorem criterion (pureRead : PureLookup m lookup) (tmp : String) (fresh : Fresh tmp) :
    (∀ ctor, observe m env s ctor .direct = observe m env s ctor (.saved tmp tmp)) ↔
      Stable m env s lookup := by
  unfold PureLookup at pureRead
  simp [Fresh, ne_comm (a := tmp)] at fresh
  obtain ⟨result, next, eq⟩ : ∃ value t, eval m env s compute = (value, t) := ⟨_, _, rfl⟩
  cases result with
  | error => simp [Stable, observe, pureRead, step, eq]
  | ok value =>
    simp [Stable, observe, pureRead, step, eq, keywords, Receiver.bind, fresh]
    constructor
    · intro same
      simpa using same (fun cls _ t => (.ok cls, t))
    · intro same ctor
      rw [same]

theorem preserves (pureRead : PureLookup m lookup) (stable : Stable m env s lookup)
    (before after : Form) (left : Valid before) (right : Valid after) (ctor : Constructor V S E) :
    observe m env s ctor before = observe m env s ctor after := by
  have direct : ∀ form, Valid form → observe m env s ctor .direct = observe m env s ctor form := by
    intro form valid
    cases form with
    | direct => rfl
    | saved assigned used =>
      obtain ⟨rfl, fresh⟩ := valid
      exact (criterion m env s lookup pureRead assigned fresh).mpr stable ctor
  exact (direct before left).symm.trans (direct after right)

end CliConstructor
