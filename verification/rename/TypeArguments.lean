import InlineBound

/-!
An explicit argument consists of a resolved name under any number
of Array and optional wrappers. Its position is part of the call.
-/
namespace TypeArguments

inductive Wrapper where | array | optional
deriving DecidableEq

structure Arg where
  wrappers : List Wrapper
  name : String
deriving DecidableEq

def read (f : String → String) (arg : Arg) := { arg with name := f arg.name }

def check (aliasName replacement : String) (a b : List Arg) :=
  decide (a.map (read (InlineBound.expand aliasName replacement)) = b)

/-- Steep can read a strict prefix of the list. Comparing all positions
    also checks the arity, including any trailing unedited arguments. -/
theorem preserves (aliasName replacement : String) (a b : List Arg)
    (before after : String → String)
    (target : before aliasName = after replacement)
    (others : ∀ name, name ≠ aliasName → before name = after name)
    (ok : check aliasName replacement a b = true) :
    a.length = b.length ∧ ∀ i : Nat,
      a[i]?.map (read before) = b[i]?.map (read after) := by
  simp only [check, decide_eq_true_eq] at ok
  have law : read after ∘ read (InlineBound.expand aliasName replacement) = read before := by
    funext arg
    by_cases h : arg.name = aliasName
    · simp [read, InlineBound.expand, h, target]
    · simp [read, InlineBound.expand, h, others arg.name h]
  subst b
  simp [Option.map_map, law]

end TypeArguments
