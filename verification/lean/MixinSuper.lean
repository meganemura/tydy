/-!
Method rename dispatch preservation under `include`, `prepend`, and `super`.

Ruby linearizes a class's ancestor chain as:
  `prepended ++ [self] ++ included ++ superclass_ancestors`
A `super` call inside a method owned by `owner` resumes lookup strictly after
`owner` in the receiver's linearized chain.

When `newName` is fresh across every owner in the receiver's ancestor chain,
renaming `oldName` to `newName` across the method table preserves both the
return value and the exact sequence of owners entered along the `super` chain
(including `NoMethodError` traces). When a prepended or included module
already defines `newName`, or when a mixin's definition is omitted from the
rename, dispatch or `super` resolution changes.
-/
namespace MixinSuper

inductive BodyOp where
  | const (n : Int)
  | superAdd (k : Int)
  | superMul (k : Int)
deriving DecidableEq, Repr

structure MethodEntry where
  owner : String
  name : String
  op : BodyOp
deriving DecidableEq, Repr

inductive LookupOutcome where
  | ok (value : Int) (trace : List String)
  | noMethod (trace : List String)
deriving DecidableEq, Repr

/-- Ruby's single-class ancestor linearization: prepended modules precede the
    class itself, included modules follow it, and superclass ancestors come last. -/
def ancestors (prepended : List String) (selfName : String)
    (included : List String) (parent : List String) : List String :=
  prepended ++ [selfName] ++ included ++ parent

def findMethod (table : List MethodEntry) (owner name : String) : Option BodyOp :=
  (table.find? fun m => m.owner == owner && m.name == name).map MethodEntry.op

/-- Evaluate a call to `name` along `chain`, recording every owner entered
    through `super`. -/
def evalChain (chain : List String) (name : String) (table : List MethodEntry) : LookupOutcome :=
  match chain with
  | [] => .noMethod []
  | owner :: rest =>
    match findMethod table owner name with
    | none => evalChain rest name table
    | some (.const n) => .ok n [owner]
    | some (.superAdd k) =>
      match evalChain rest name table with
      | .ok v tr => .ok (v + k) (owner :: tr)
      | .noMethod tr => .noMethod (owner :: tr)
    | some (.superMul k) =>
      match evalChain rest name table with
      | .ok v tr => .ok (v * k) (owner :: tr)
      | .noMethod tr => .noMethod (owner :: tr)

def renameEntry (oldName newName : String) (m : MethodEntry) : MethodEntry :=
  if m.name == oldName then { m with name := newName } else m

def renameTable (oldName newName : String) (table : List MethodEntry) : List MethodEntry :=
  table.map (renameEntry oldName newName)

def fresh (newName : String) (chain : List String) (table : List MethodEntry) : Bool :=
  chain.all fun owner => (findMethod table owner newName).isNone

private theorem findMethod_rename (oldName newName owner : String) (table : List MethodEntry)
    (hfresh : (findMethod table owner newName).isNone = true) :
    findMethod (renameTable oldName newName table) owner newName =
      findMethod table owner oldName := by
  induction table with
  | nil => rfl
  | cons m rest ih =>
    unfold findMethod renameTable at *
    by_cases hown : m.owner = owner
    · by_cases hold : m.name = oldName
      · simp [renameEntry, hown, hold]
      · by_cases hnew : m.name = newName
        · simp [hown, hnew] at hfresh
        · have hrest : ((List.find? (fun m => m.owner == owner && m.name == newName) rest).map
              MethodEntry.op).isNone = true := by
            simpa [hown, hnew] using hfresh
          simpa [renameEntry, hown, hold, hnew] using ih hrest
    · have hrest : ((List.find? (fun m => m.owner == owner && m.name == newName) rest).map
          MethodEntry.op).isNone = true := by
        simpa [hown] using hfresh
      by_cases hold : m.name = oldName <;> simpa [renameEntry, hown, hold] using ih hrest

/-- Renaming `oldName` to a fresh `newName` across any `prepend` / `include` /
    `superclass` ancestor chain preserves the return value and exact `super`
    dispatch trace. -/
theorem rename_preserves_chain (oldName newName : String) (chain : List String)
    (table : List MethodEntry) (hfresh : fresh newName chain table = true) :
    evalChain chain newName (renameTable oldName newName table) =
      evalChain chain oldName table := by
  induction chain with
  | nil => rfl
  | cons owner rest ih =>
    simp only [fresh, List.all_cons, Bool.and_eq_true] at hfresh
    obtain ⟨hhead, htail⟩ := hfresh
    have hfind := findMethod_rename oldName newName owner table hhead
    have hrest := ih htail
    simp only [evalChain, hfind, hrest]

/-- A prepended module precedes `selfName` in `ancestors`. -/
theorem prepend_before_self (p selfName : String) (included parent : List String) :
    ancestors [p] selfName included parent = p :: selfName :: (included ++ parent) := by
  simp [ancestors]

/-- An included module follows `selfName` and precedes `parent` in `ancestors`. -/
theorem include_between_self_and_parent (selfName inc : String) (parent : List String) :
    ancestors [] selfName [inc] parent = selfName :: inc :: parent := by
  simp [ancestors]

/-- A prepended module that already defines `newName` shadows `selfName`
    when `selfName` is renamed to `newName`. -/
theorem prepend_shadow_breaks_dispatch (wrapper selfName base oldName newName : String)
    (shadowVal selfDelta baseVal : Int)
    (hne : oldName ≠ newName) (hw : wrapper ≠ selfName) (hwb : wrapper ≠ base) (hsb : selfName ≠ base) :
    evalChain (ancestors [wrapper] selfName [] [base]) newName
      [⟨wrapper, newName, .const shadowVal⟩,
       ⟨selfName, newName, .superAdd selfDelta⟩,
       ⟨base, newName, .const baseVal⟩] ≠
    evalChain (ancestors [wrapper] selfName [] [base]) oldName
      [⟨wrapper, newName, .const shadowVal⟩,
       ⟨selfName, oldName, .superAdd selfDelta⟩,
       ⟨base, oldName, .const baseVal⟩] := by
  simp [ancestors, evalChain, findMethod, Ne.symm hne, hw, hwb, hsb, Ne.symm hw, Ne.symm hwb]

/-- An included module that already defines `newName` intercepts `super` from
    `selfName` when `selfName` and `base` are renamed to `newName`. -/
theorem include_shadow_breaks_super (selfName disc base oldName newName : String)
    (shadowVal selfDelta baseVal : Int)
    (hne : oldName ≠ newName) (hsd : selfName ≠ disc) (hsb : selfName ≠ base) (hdb : disc ≠ base) :
    evalChain (ancestors [] selfName [disc] [base]) newName
      [⟨disc, newName, .const shadowVal⟩,
       ⟨selfName, newName, .superAdd selfDelta⟩,
       ⟨base, newName, .const baseVal⟩] ≠
    evalChain (ancestors [] selfName [disc] [base]) oldName
      [⟨disc, newName, .const shadowVal⟩,
       ⟨selfName, oldName, .superAdd selfDelta⟩,
       ⟨base, oldName, .const baseVal⟩] := by
  simp [ancestors, evalChain, findMethod, Ne.symm hne, hsd, hsb, hdb, Ne.symm hsd, Ne.symm hdb]

/-- Omitting an included module from the rename causes `selfName`'s `super`
    to skip the module and jump directly to `base`. -/
theorem omitted_mixin_breaks_super (selfName disc base oldName newName : String)
    (discDelta selfDelta baseVal : Int)
    (hne : oldName ≠ newName) (hsd : selfName ≠ disc) (hsb : selfName ≠ base) (hdb : disc ≠ base) :
    evalChain (ancestors [] selfName [disc] [base]) newName
      [⟨disc, oldName, .superAdd discDelta⟩,
       ⟨selfName, newName, .superAdd selfDelta⟩,
       ⟨base, newName, .const baseVal⟩] ≠
    evalChain (ancestors [] selfName [disc] [base]) oldName
      [⟨disc, oldName, .superAdd discDelta⟩,
       ⟨selfName, oldName, .superAdd selfDelta⟩,
       ⟨base, oldName, .const baseVal⟩] := by
  simp [ancestors, evalChain, findMethod, hne, hsd, hsb, hdb, Ne.symm hsd, Ne.symm hdb]

structure Side where
  chain : List String
  called : String
  table : List MethodEntry
  observed : Option LookupOutcome
deriving DecidableEq, Repr

def agrees (s : Side) : Bool :=
  s.observed == some (evalChain s.chain s.called s.table)

def check (before after : Side) : Bool :=
  agrees before && agrees after &&
    decide (evalChain before.chain before.called before.table =
            evalChain after.chain after.called after.table)

theorem preserved (before after : Side) (ok : check before after = true) :
    before.observed = after.observed ∧
      some (evalChain before.chain before.called before.table) = before.observed ∧
      some (evalChain after.chain after.called after.table) = after.observed := by
  simp only [check, agrees, Bool.and_eq_true, beq_iff_eq, decide_eq_true_eq] at ok
  obtain ⟨⟨hb, ha⟩, same⟩ := ok
  refine ⟨?_, hb.symm, ha.symm⟩
  rw [hb, ha, same]

theorem missing_rejected (s : Side) (h : s.observed = none) : agrees s = false := by
  simp [agrees, h]

theorem wrong_owner_rejected (s : Side)
    (h : s.observed ≠ some (evalChain s.chain s.called s.table)) : agrees s = false := by
  simp [agrees, h]

/-- A later `include` is inserted before an earlier one. -/
theorem later_include_precedes (selfName later earlier parent : String) :
    ancestors [] selfName [later, earlier] [parent] = [selfName, later, earlier, parent] := by
  simp [ancestors]

/-- A later `prepend` is inserted before an earlier one. -/
theorem later_prepend_precedes (later earlier selfName parent : String) :
    ancestors [later, earlier] selfName [] [parent] = [later, earlier, selfName, parent] := by
  simp [ancestors]

/-- `super` with no definition after the caller is `NoMethodError` at that caller. -/
theorem no_superclass_method (owner parent name : String) (k : Int) (distinct : owner ≠ parent) :
    evalChain [owner, parent] name [⟨owner, name, .superAdd k⟩] = .noMethod [owner] := by
  simp [evalChain, findMethod, distinct]

theorem two_include_value :
    evalChain ["Item", "Extra", "Discount", "Base"] "total"
      [⟨"Item", "total", .superAdd 10⟩, ⟨"Extra", "total", .superAdd 1⟩,
       ⟨"Discount", "total", .superAdd (-5)⟩, ⟨"Base", "total", .const 5⟩] =
      .ok 11 ["Item", "Extra", "Discount", "Base"] := by decide

theorem two_prepend_value :
    evalChain ["Shell", "Wrapper", "Item", "Base"] "total"
      [⟨"Shell", "total", .superAdd 2⟩, ⟨"Wrapper", "total", .superAdd 1⟩,
       ⟨"Item", "total", .superAdd 10⟩, ⟨"Base", "total", .const 100⟩] =
      .ok 113 ["Shell", "Wrapper", "Item", "Base"] := by decide

end MixinSuper
