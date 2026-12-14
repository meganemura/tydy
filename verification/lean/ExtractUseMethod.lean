-- Semantic preservation and counterexamples for `tydy extract` and
-- `tydy use-method`: local dataflow across a cut, nullable early-return flags,
-- `yield` refusal, and single-vs-double evaluation in `use-method`.

namespace ExtractUseMethod

-- 1. Extract: nullable early return with an explicit flag vs naive nil check.
inductive CutExit where
  | earlyReturn (v : Option Int)
  | fallthrough
  deriving DecidableEq, Repr

def runBefore (cut : CutExit) (afterVal : Int) : Option Int :=
  match cut with
  | .earlyReturn v => v
  | .fallthrough => some afterVal

def runExtractedWithFlag (cut : CutExit) (afterVal : Int) : Option Int :=
  let (returned, val) :=
    match cut with
    | .earlyReturn v => (true, v)
    | .fallthrough => (false, none)
  if returned then val else some afterVal

-- Naive extraction that omits the boolean flag and treats `nil` as fallthrough.
def runExtractedNaive (cut : CutExit) (afterVal : Int) : Option Int :=
  let val :=
    match cut with
    | .earlyReturn v => v
    | .fallthrough => none
  match val with
  | some v => some v
  | none => some afterVal

theorem extract_early_return_flag_preserves (cut : CutExit) (afterVal : Int) :
    runBefore cut afterVal = runExtractedWithFlag cut afterVal := by
  cases cut <;> rfl

theorem extract_early_return_without_flag_diverges (afterVal : Int) :
    runBefore (.earlyReturn none) afterVal ≠ runExtractedNaive (.earlyReturn none) afterVal := by
  simp [runBefore, runExtractedNaive]

-- 2. Extract: moving `yield` into a helper without block forwarding raises
-- LocalJumpError.
inductive YieldOutcome where
  | yielded (v : Int)
  | localJumpError
  deriving DecidableEq, Repr

def yieldInCaller (hasBlock : Bool) (v : Int) : YieldOutcome :=
  if hasBlock then .yielded v else .localJumpError

def yieldInHelperWithoutBlock (v : Int) : YieldOutcome :=
  yieldInCaller false v

theorem extract_yield_diverges (v : Int) :
    yieldInCaller true v ≠ yieldInHelperWithoutBlock v := by
  simp [yieldInCaller, yieldInHelperWithoutBlock]

-- 3. Use-method: pure local variable preserves value and evaluation count,
-- whereas a stateful receiver call evaluated twice diverges when collapsed to
-- one argument.
structure Row where
  price : Int
  qty : Int
  deriving DecidableEq, Repr

def inlineProduct (r : Row) : Int := r.price * r.qty
def helperLineTotal (r : Row) : Int := r.price * r.qty

theorem use_method_local_preserves (r : Row) :
    inlineProduct r = helperLineTotal r := rfl

-- Stateful sequence of two distinct rows returned by successive calls to `next_row`.
def statefulBefore (r1 r2 : Row) : Int × Nat :=
  (r1.price * r2.qty, 2)

def statefulAfterUseMethod (r1 : Row) : Int × Nat :=
  (helperLineTotal r1, 1)

theorem use_method_stateful_diverges (r1 r2 : Row) :
    statefulBefore r1 r2 ≠ statefulAfterUseMethod r1 := by
  intro h
  simp [statefulBefore, statefulAfterUseMethod] at h

-- Translation validation record for extract / use-method replays.
inductive CommandKind where
  | extract
  | useMethod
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

end ExtractUseMethod
