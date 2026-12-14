-- Semantic preservation and counterexamples for method relocation commands:
-- `move`, `static`, `instance`, and `extract-module`.

namespace MethodRelocation

-- 1. Move: moving Owner#m(target, arg) -> Target#m(arg) preserves behavior
-- when the body reads only `target` and `arg`, and diverges if it reads
-- Owner's instance variable.
structure ObjState where
  ivar : Int
  deriving DecidableEq, Repr

def moveBefore (owner target : ObjState) (arg : Int) (readsOwnerIvar : Bool) : Int :=
  if readsOwnerIvar then owner.ivar + target.ivar + arg else target.ivar + arg

def moveAfter (target : ObjState) (arg : Int) (readsOwnerIvar : Bool) : Int :=
  if readsOwnerIvar then target.ivar + target.ivar + arg else target.ivar + arg

theorem move_pure_preserves (owner target : ObjState) (arg : Int) :
    moveBefore owner target arg false = moveAfter target arg false := rfl

theorem move_reads_owner_ivar_diverges (owner target : ObjState) (arg : Int)
    (hne : owner.ivar ≠ target.ivar) :
    moveBefore owner target arg true ≠ moveAfter target arg true := by
  simp [moveBefore, moveAfter]
  omega

-- 2. Static: moving Owner#m(arg) -> Owner.m(arg) preserves behavior when the
-- body does not read instance state, and diverges if it reads an ivar (which
-- is nil / 0 on the singleton class).
def staticBefore (inst : ObjState) (arg : Int) (readsIvar : Bool) : Int :=
  if readsIvar then inst.ivar + arg else arg * 2

def staticAfter (arg : Int) (readsIvar : Bool) : Int :=
  if readsIvar then 0 + arg else arg * 2

theorem static_pure_preserves (inst : ObjState) (arg : Int) :
    staticBefore inst arg false = staticAfter arg false := rfl

theorem static_reads_ivar_diverges (inst : ObjState) (arg : Int)
    (hnz : inst.ivar ≠ 0) :
    staticBefore inst arg true ≠ staticAfter arg true := by
  simp [staticBefore, staticAfter]
  omega

-- 3. Instance: moving Owner.m(x, arg) -> Owner#m(arg) preserves behavior when
-- every caller dispatches on an Owner instance; an unrewritten singleton call
-- raises NoMethodError.
inductive CallResult where
  | ok (v : Int)
  | noMethod
  deriving DecidableEq, Repr

def instanceBefore (x : ObjState) (arg : Int) : CallResult :=
  .ok (x.ivar + arg)

def instanceAfterRewritten (x : ObjState) (arg : Int) : CallResult :=
  .ok (x.ivar + arg)

def instanceAfterUnrewrittenSingleton : CallResult :=
  .noMethod

theorem instance_rewritten_preserves (x : ObjState) (arg : Int) :
    instanceBefore x arg = instanceAfterRewritten x arg := rfl

theorem instance_singleton_caller_diverges (x : ObjState) (arg : Int) :
    instanceBefore x arg ≠ instanceAfterUnrewrittenSingleton := by
  simp [instanceBefore, instanceAfterUnrewrittenSingleton]

-- 4. Extract-module: moving Owner#m into included module Mod preserves lookup
-- when no earlier module in Owner's ancestor chain shadows m.
def lookupFirst (chain : List (String × Option Int)) : Option Int :=
  match chain with
  | [] => none
  | (_, some v) :: _ => some v
  | (_, none) :: rest => lookupFirst rest

theorem extract_module_preserves_lookup (v : Int) (rest : List (String × Option Int)) :
    lookupFirst (("Owner", some v) :: rest) =
      lookupFirst (("Owner", none) :: ("Mod", some v) :: rest) := rfl

theorem extract_module_shadowed_diverges (v shadow : Int) (hne : v ≠ shadow)
    (rest : List (String × Option Int)) :
    lookupFirst (("Owner", some v) :: ("Earlier", some shadow) :: rest) ≠
      lookupFirst (("Owner", none) :: ("Earlier", some shadow) :: ("Mod", some v) :: rest) := by
  simp [lookupFirst, hne]

-- Translation validation record.
inductive CommandKind where
  | move
  | static
  | instance
  | extractModule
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

end MethodRelocation
