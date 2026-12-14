-- Semantic preservation and counterexamples for delete and parameter edits:
-- delete, add, param, require-keyword, omit-default, inline-param, group,
-- and data-keywords.

namespace ParameterEdits

inductive CallOutcome where
  | val (n : Int)
  | noMethodError
  | argumentError
  deriving DecidableEq, Repr

-- 1. delete: removing an uncalled method leaves active callers unchanged;
-- deleting a called method turns its call into NoMethodError.
def callActive (targetDeleted : Bool) (activeCallsTarget : Bool) (n : Int) : CallOutcome :=
  if activeCallsTarget && targetDeleted then .noMethodError else .val n

theorem delete_unused_preserves (n : Int) :
    callActive false false n = callActive true false n := rfl

theorem delete_called_diverges (n : Int) :
    callActive false true n ≠ callActive true true n := by
  simp [callActive]

-- 2. add: adding an optional keyword parameter with default `d` preserves
-- existing calls that omit it.
def withOptionalDefault (supplied : Option Int) (defaultVal : Int) : Int :=
  match supplied with
  | some v => v
  | none => defaultVal

theorem add_optional_keyword_preserves (defaultVal : Int) :
    withOptionalDefault none defaultVal = defaultVal := rfl

-- 3. param: renaming a keyword parameter and every call label preserves the
-- bound value; leaving a call with the old label raises ArgumentError.
def bindKeyword (expectedLabel passedLabel : String) (v : Int) : CallOutcome :=
  if expectedLabel == passedLabel then .val v else .argumentError

theorem param_rename_preserves (oldLabel newLabel : String) (v : Int) :
    bindKeyword oldLabel oldLabel v = bindKeyword newLabel newLabel v := by
  simp [bindKeyword]

theorem param_unrewritten_diverges (oldLabel newLabel : String) (v : Int)
    (hne : newLabel ≠ oldLabel) :
    bindKeyword oldLabel oldLabel v ≠ bindKeyword newLabel oldLabel v := by
  simp [bindKeyword, hne]

-- 4. require-keyword: supplying `defaultVal` where omitted and making the
-- keyword required preserves the bound value; omitting it raises ArgumentError.
def bindRequired (supplied : Option Int) : CallOutcome :=
  match supplied with
  | some v => .val v
  | none => .argumentError

theorem require_keyword_preserves (defaultVal : Int) :
    CallOutcome.val (withOptionalDefault none defaultVal) = bindRequired (some defaultVal) := rfl

theorem require_keyword_omitted_diverges (defaultVal : Int) :
    CallOutcome.val (withOptionalDefault none defaultVal) ≠ bindRequired none := by
  simp [withOptionalDefault, bindRequired]

-- 5. omit-default: omitting a supplied argument equal to `defaultVal`
-- preserves the bound value; omitting a distinct value diverges.
theorem omit_default_preserves (defaultVal : Int) :
    withOptionalDefault (some defaultVal) defaultVal = withOptionalDefault none defaultVal := rfl

theorem omit_non_default_diverges (v defaultVal : Int) (hne : v ≠ defaultVal) :
    withOptionalDefault (some v) defaultVal ≠ withOptionalDefault none defaultVal := by
  simp [withOptionalDefault, hne]

-- 6. inline-param: replacing a parameter that every caller supplies with `c`
-- by a local `c` preserves the value; distinct caller values diverge.
theorem inline_param_preserves (c : Int) :
    (fun x : Int => x + 1) c = c + 1 := rfl

theorem inline_param_distinct_diverges (c1 c2 : Int) (hne : c1 ≠ c2) :
    c1 + 1 ≠ c2 + 1 := by
  omega

-- 7 & 8. group & data-keywords: packing (a, b) into a Data record preserves
-- both field reads, and keyword construction produces the same Data record.
structure PairData where
  a : Int
  b : Int
  deriving DecidableEq, Repr

theorem group_data_preserves (a b : Int) :
    let p : PairData := { a := a, b := b }
    (p.a, p.b) = (a, b) := rfl

theorem data_keywords_preserves (a b : Int) :
    PairData.mk a b = { a := a, b := b } := rfl

-- Translation validation record.
inductive CommandKind where
  | delete
  | add
  | param
  | requireKeyword
  | omitDefault
  | inlineParam
  | group
  | dataKeywords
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

end ParameterEdits
