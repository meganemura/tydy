/-!
`pull-up` and `push-down` visibility, override, and `super` preservation.

Moving a method between a superclass `Base` and a subclass `Gift < Base`
preserves behavior only when every receiver that calls the method still
resolves to an equivalent body, no `super` call loses its superclass target,
and every helper the moved body calls exists on the destination class.
-/
namespace HierarchyMove

inductive Visibility where
  | pub
  | priv
deriving DecidableEq, Repr

inductive Body where
  | const (n : Int)
  | callHelper (helper : String) (delta : Int)
  | superAdd (delta : Int)
deriving DecidableEq, Repr

structure MethodDecl where
  owner : String
  name : String
  vis : Visibility
  body : Body
deriving DecidableEq, Repr

inductive Outcome where
  | ok (value : Int)
  | noMethod
deriving DecidableEq, Repr

def findMethod (decls : List MethodDecl) (owner name : String) : Option MethodDecl :=
  decls.find? fun m => m.owner == owner && m.name == name

def lookup (chain : List String) (name : String) (decls : List MethodDecl) :
    Option (MethodDecl × List String) :=
  match chain with
  | [] => none
  | owner :: rest =>
    match findMethod decls owner name with
    | some m => some (m, rest)
    | none => lookup rest name decls

/-- Evaluate a public external call `receiver.name` along `chain`.
    Internal helper calls (`callHelper`) may invoke private methods on `self`.
    `superAdd` resumes lookup in `rest` (strictly above the defining owner). -/
def evalCall (chain : List String) (name : String) (decls : List MethodDecl) : Outcome :=
  match lookup chain name decls with
  | none => .noMethod
  | some (m, rest) =>
    if m.vis == .priv then
      .noMethod
    else
      match m.body with
      | .const n => .ok n
      | .callHelper helper delta =>
        match lookup chain helper decls with
        | some (hm, _) =>
          match hm.body with
          | .const v => .ok (v + delta)
          | _ => .noMethod
        | none => .noMethod
      | .superAdd delta =>
        match lookup rest name decls with
        | some (sm, _) =>
          match sm.body with
          | .const v => .ok (v + delta)
          | _ => .noMethod
        | none => .noMethod

structure Query where
  chain : List String
  method : String
deriving DecidableEq, Repr

structure Side where
  decls : List MethodDecl
  queries : List Query
  observed : Option (List Outcome)
deriving DecidableEq, Repr

def evalAll (decls : List MethodDecl) (queries : List Query) : List Outcome :=
  queries.map fun q => evalCall q.chain q.method decls

def agrees (s : Side) : Bool :=
  s.observed == some (evalAll s.decls s.queries)

def check (before after : Side) : Bool :=
  agrees before && agrees after &&
    decide (evalAll before.decls before.queries = evalAll after.decls after.queries)

theorem preserved (before after : Side) (ok : check before after = true) :
    before.observed = after.observed ∧
      some (evalAll before.decls before.queries) = before.observed ∧
      some (evalAll after.decls after.queries) = after.observed := by
  simp only [check, agrees, Bool.and_eq_true, beq_iff_eq, decide_eq_true_eq] at ok
  obtain ⟨⟨hb, ha⟩, same⟩ := ok
  refine ⟨?_, hb.symm, ha.symm⟩
  rw [hb, ha, same]

theorem missing_rejected (s : Side) (h : s.observed = none) : agrees s = false := by
  simp [agrees, h]

theorem fabricated_rejected (s : Side)
    (h : s.observed ≠ some (evalAll s.decls s.queries)) : agrees s = false := by
  simp [agrees, h]

/-- Pulling up a method that calls a superclass helper preserves `Gift`'s call. -/
theorem pull_up_preserves_subclass (v delta : Int) :
    evalCall ["Gift", "Base"] "total"
      [⟨"Base", "base_fee", .pub, .const v⟩, ⟨"Gift", "total", .pub, .callHelper "base_fee" delta⟩] =
    evalCall ["Gift", "Base"] "total"
      [⟨"Base", "base_fee", .pub, .const v⟩, ⟨"Base", "total", .pub, .callHelper "base_fee" delta⟩] := by
  simp [evalCall, lookup, findMethod]

/-- Pushing down a method preserves `Gift`'s call. -/
theorem push_down_preserves_subclass (v delta : Int) :
    evalCall ["Gift", "Base"] "total"
      [⟨"Base", "base_fee", .pub, .const v⟩, ⟨"Base", "total", .pub, .callHelper "base_fee" delta⟩] =
    evalCall ["Gift", "Base"] "total"
      [⟨"Base", "base_fee", .pub, .const v⟩, ⟨"Gift", "total", .pub, .callHelper "base_fee" delta⟩] := by
  simp [evalCall, lookup, findMethod]

/-- Pulling up a `super`-calling override from `Gift` into `Base` loses its
    superclass target and turns `.ok (v + delta)` into `.noMethod`. -/
theorem pull_up_super_breaks (v delta : Int) :
    evalCall ["Gift", "Base"] "total"
      [⟨"Base", "total", .pub, .const v⟩, ⟨"Gift", "total", .pub, .superAdd delta⟩] ≠
    evalCall ["Gift", "Base"] "total"
      [⟨"Base", "total", .pub, .superAdd delta⟩] := by
  simp [evalCall, lookup, findMethod]

/-- Pulling up a method that calls a subclass-only private helper makes a call
    on `Base` fail with `.noMethod`. -/
theorem pull_up_missing_helper_breaks_base (v delta : Int) :
    evalCall ["Base"] "total"
      [⟨"Base", "total", .pub, .callHelper "wrap_fee" delta⟩,
       ⟨"Gift", "wrap_fee", .priv, .const v⟩] = .noMethod := by
  simp [evalCall, lookup, findMethod]

/-- Pushing `Base#total` down to `Gift` breaks a caller typed as `Base`. -/
theorem push_down_breaks_base_caller (v : Int) :
    evalCall ["Base"] "total" [⟨"Base", "total", .pub, .const v⟩] ≠
    evalCall ["Base"] "total" [⟨"Gift", "total", .pub, .const v⟩] := by
  simp [evalCall, lookup, findMethod]

end HierarchyMove
