-- Semantic preservation and counterexamples for type-verified RuboCop rewrites:
-- Style/ArrayFirstLast, Style/NumericPredicate, Performance/Count, and
-- Style/HashEachMethods.

namespace CopRewrite

inductive CopKind where
  | arrayFirstLast
  | numericPredicate
  | performanceCount
  | hashEachMethods
  deriving DecidableEq, Repr

-- 1. Style/ArrayFirstLast: arr[0] <-> arr.first and arr[-1] <-> arr.last
-- on an unmodified Array.
def arrayIndexZero {α : Type} (xs : List α) : Option α := xs[0]?
def arrayFirst {α : Type} (xs : List α) : Option α := xs.head?

def arrayIndexNegOne {α : Type} : List α → Option α
  | [] => none
  | [x] => some x
  | _ :: xs => arrayIndexNegOne xs

def arrayLast {α : Type} (xs : List α) : Option α := xs.getLast?

theorem array_zero_eq_first {α : Type} (xs : List α) :
    arrayIndexZero xs = arrayFirst xs := by
  cases xs <;> rfl

theorem array_neg_one_eq_last {α : Type} (xs : List α) :
    arrayIndexNegOne xs = arrayLast xs := by
  induction xs with
  | nil => rfl
  | cons x xs ih =>
      cases xs with
      | nil => rfl
      | cons y ys =>
          simp only [arrayIndexNegOne, arrayLast, List.getLast?_cons_cons] at ih ⊢
          exact ih

-- 2. Style/NumericPredicate: x > 0, x < 0, x == 0 on Int vs nil.
inductive NumVal where
  | int (n : Int)
  | nilVal
  deriving DecidableEq, Repr

inductive Outcome where
  | boolVal (b : Bool)
  | noMethodError
  deriving DecidableEq, Repr

def eqZeroBefore : NumVal → Outcome
  | .int n => .boolVal (decide (n = 0))
  | .nilVal => .boolVal false

def zeroPredicateAfter : NumVal → Outcome
  | .int n => .boolVal (decide (n = 0))
  | .nilVal => .noMethodError

theorem int_eq_zero_preserved (n : Int) :
    eqZeroBefore (.int n) = zeroPredicateAfter (.int n) := rfl

theorem nil_eq_zero_diverges :
    eqZeroBefore .nilVal ≠ zeroPredicateAfter .nilVal := by
  decide

-- 3. Performance/Count: xs.select { p }.count <-> xs.count { p } for pure
-- predicates, vs a block that breaks early.
theorem select_count_eq_countP {α : Type} (p : α → Bool) (xs : List α) :
    (xs.filter p).length = xs.countP p := by
  simp [List.countP_eq_length_filter]

inductive CountOutcome where
  | count (n : Nat)
  | breakValue (n : Nat)
  | noMethodOnBreak
  deriving DecidableEq, Repr

-- When a block executes `break 7`, `xs.select { break 7 }.count` calls
-- `7.count` (NoMethodError), whereas `xs.count { break 7 }` returns `7`.
def selectCountWithBreak : Bool → CountOutcome
  | true => .noMethodOnBreak
  | false => .count 0

def directCountWithBreak : Bool → CountOutcome
  | true => .breakValue 7
  | false => .count 0

theorem select_count_break_diverges :
    selectCountWithBreak true ≠ directCountWithBreak true := by
  decide

-- 4. Style/HashEachMethods: h.each { |k, _v| ... } -> h.each_key { |k| ... }
-- preserves yielded keys and returns the hash itself, whereas h.keys.each
-- returns the keys array.
inductive HashReturn where
  | hashSelf
  | keysArray
  deriving DecidableEq, Repr

def eachKeyYields {K V : Type} (entries : List (K × V)) : List K :=
  entries.map Prod.fst

theorem hash_each_key_preserves_yields {K V : Type} (entries : List (K × V)) :
    (entries.map (fun kv => kv.1)) = eachKeyYields entries := rfl

theorem keys_each_return_diverges :
    HashReturn.keysArray ≠ HashReturn.hashSelf := by
  decide

-- Translation validation record for a single cop rewrite case.
structure CopCase where
  cop : CopKind
  written : Bool
  beforeObserved : Option String
  afterObserved : Option String
  deriving DecidableEq, Repr

def valid (c : CopCase) : Bool :=
  match c.beforeObserved, c.afterObserved with
  | some b, some a =>
      if c.written then b == a else b != a
  | _, _ => false

theorem preserved (c : CopCase) (h : valid c = true) (hw : c.written = true) :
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

theorem missing_rejected (c : CopCase) (h : c.afterObserved = none) :
    valid c = false := by
  unfold valid
  cases c.beforeObserved <;> simp [h]

theorem fabricated_rejected (cop : CopKind) (b a : String) (hne : b ≠ a) :
    valid { cop := cop, written := true, beforeObserved := some b, afterObserved := some a } = false := by
  simp [valid, hne]

end CopRewrite
