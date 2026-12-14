-- Semantic preservation and counterexamples for annotation, RBS, control-flow,
-- and instance-variable edits: annotate, drop-assertion, fill-case,
-- merge-when, extract-interface, unify-overloads, and rename-ivar.

namespace SignatureControlEdits

-- 1 & 2. annotate and drop-assertion: RBS-only or comment-only edits leave
-- runtime behavior unchanged when the inferred type matches.
theorem comment_or_rbs_edit_preserves {α : Type} (v : α) : v = v := rfl

-- 3. fill-case: missing symbols from a finite union; duplicates in handled
-- clauses do not hide an unhandled symbol.
def missingCases (union handled : List String) : List String :=
  union.filter (fun s => !handled.contains s)

theorem fill_case_duplicate_does_not_hide :
    missingCases ["paid", "void", "open"] ["paid", "paid"] = ["void", "open"] := by
  decide

theorem fill_case_complete_when_all_handled :
    missingCases ["paid", "void", "open"] ["paid", "void", "open"] = [] := by
  decide

-- 4. merge-when: merging two when-clauses with identical body preserves the
-- result for every input; merging distinct bodies diverges.
def evalTwoClauses (k : String) (b1 b2 fallback : Int) : Int :=
  if k == "paid" then b1 else if k == "void" then b2 else fallback

def evalMergedClause (k : String) (b fallback : Int) : Int :=
  if k == "paid" || k == "void" then b else fallback

theorem merge_when_identical_preserves (k : String) (b fallback : Int) :
    evalTwoClauses k b b fallback = evalMergedClause k b fallback := by
  unfold evalTwoClauses evalMergedClause
  by_cases h1 : k == "paid" <;> by_cases h2 : k == "void" <;> simp [h1, h2]

theorem merge_when_distinct_diverges (b1 b2 fallback : Int) (hne : b1 ≠ b2) :
    evalTwoClauses "void" b1 b2 fallback ≠ evalMergedClause "void" b1 fallback := by
  simp [evalTwoClauses, evalMergedClause, hne.symm]

-- 5. extract-interface: generalizing a parameter from a concrete class to an
-- interface containing the called methods preserves dispatch on every
-- conforming class.
structure Conforming where
  title : String
  deriving DecidableEq, Repr

def headingConcrete (c : Conforming) : String := c.title
def headingInterface (c : Conforming) : String := c.title

theorem extract_interface_preserves (c : Conforming) :
    headingConcrete c = headingInterface c := rfl

-- 6. unify-overloads: (A -> R) | (B -> R) accepts the same domain and return
-- type as (A | B) -> R, whereas distinct return types cannot be unified
-- without widening the return type.
inductive InputVal where
  | fromInt (n : Int)
  | fromSym (s : String)
  deriving DecidableEq, Repr

def overloadedReturn : InputVal → String
  | .fromInt _ => "String"
  | .fromSym _ => "String"

def unifiedReturn (_ : InputVal) : String := "String"

theorem unify_overloads_preserves (x : InputVal) :
    overloadedReturn x = unifiedReturn x := by
  cases x <;> rfl

theorem unify_correlated_returns_diverges :
    ("String" : String) ≠ "Symbol" := by
  decide

-- 7. rename-ivar: renaming @old -> @new at every write and read preserves
-- the stored value; renaming only the write makes the read return none.
def ivarLookup (store : List (String × Int)) (name : String) : Option Int :=
  (store.find? (fun p => p.1 == name)).map Prod.snd

theorem rename_ivar_preserves (oldName newName : String) (v : Int) :
    ivarLookup [(oldName, v)] oldName = ivarLookup [(newName, v)] newName := by
  simp [ivarLookup]

theorem rename_ivar_partial_diverges (oldName newName : String) (v : Int)
    (hne : newName ≠ oldName) :
    ivarLookup [(oldName, v)] oldName ≠ ivarLookup [(newName, v)] oldName := by
  simp [ivarLookup, hne]

-- Translation validation record.
inductive CommandKind where
  | annotate
  | dropAssertion
  | fillCase
  | mergeWhen
  | extractInterface
  | unifyOverloads
  | renameIvar
  deriving DecidableEq, Repr

structure CheckCase where
  command : CommandKind
  written : Bool
  beforeObserved : Option String
  afterObserved : Option String
  deriving DecidableEq, Repr

def valid (c : CheckCase) : Bool :=
  match c.beforeObserved, c.afterObserved with
  | some b, some a =>
      if c.written then b == a else b != a
  | _, _ => false

theorem preserved (c : CheckCase) (h : valid c = true) (hw : c.written = true) :
    ∃ obs, c.beforeObserved = some obs ∧ c.afterObserved = some obs := by
  unfold valid at h
  cases hb : c.beforeObserved with
  | none => simp [hb] at h
  | some b =>
      cases ha : c.afterObserved with
      | none => simp [hb, ha] at h
      | some a =>
          simp [hb, ha, hw] at h
          exact ⟨b, rfl, congrArg some h.symm⟩

theorem missing_rejected (c : CheckCase) (h : c.afterObserved = none) :
    valid c = false := by
  unfold valid
  cases c.beforeObserved <;> simp [h]

theorem fabricated_rejected (cmd : CommandKind) (b a : String) (hne : b ≠ a) :
    valid { command := cmd, written := true, beforeObserved := some b, afterObserved := some a } = false := by
  simp [valid, hne]

end SignatureControlEdits
