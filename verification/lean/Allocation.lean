import Receiver

/-! A model of mutable string literals with identity and destructive append. -/
namespace Allocation

open Receiver

abbrev Heap := List String
abbrev Ref := Nat

def allocate (value : String) (heap : Heap) : Result Heap Unit Ref :=
  (.ok heap.length, heap ++ [value])

def model : Model Ref Heap Unit where
  atom
    | .str value, heap => allocate value heap
    | _, heap => (.error (), heap)
  send
    | self, "<<", [arg], heap =>
      match heap[self]?, heap[arg]? with
      | some x, some y => (.ok self, heap.set self (x ++ y))
      | _, _ => (.error (), heap)
    | _, _, _, heap => (.error (), heap)

/-- Evaluate the same expression as the receiver of << and again as the result. -/
def useTwice (env : String → Ref) (e : Expr) (suffix : String) (heap : Heap) : Result Heap Unit Ref :=
  step (eval model env heap (.call e "<<" (.cons (.atom (.str suffix)) .nil))) fun _ state =>
    eval model env state e

private def emptyEnv : String → Ref := fun _ => 0

def shared (value suffix : String) (heap : Heap) : Result Heap Unit Ref :=
  step (eval model emptyEnv heap (.atom (.str value))) fun ref state =>
    useTwice (bind emptyEnv "text" ref) (.read "text") suffix state

def duplicated (value suffix : String) (heap : Heap) : Result Heap Unit Ref :=
  useTwice emptyEnv (.atom (.str value)) suffix heap

def observe (out : Result Heap Unit Ref) : Option String :=
  match out with
  | (.ok ref, heap) => heap[ref]?
  | (.error _, _) => none

theorem shared_value (value suffix : String) (heap : Heap) :
    observe (shared value suffix heap) = some (value ++ suffix) := by
  simp [observe, shared, useTwice, eval, arguments, Receiver.bind, step, model, allocate,
    List.set_append_right]

theorem duplicated_value (value suffix : String) (heap : Heap) :
    observe (duplicated value suffix heap) = some value := by
  simp [observe, duplicated, useTwice, eval, arguments, step, model, allocate,
    List.set_append_right]

theorem mutation_lost (value suffix : String) (heap : Heap) (nonempty : suffix ≠ "") :
    observe (shared value suffix heap) ≠ observe (duplicated value suffix heap) := by
  intro h
  rw [shared_value, duplicated_value] at h
  have same := congrArg String.data (Option.some.inj h)
  simp [String.data_append] at same
  exact nonempty (String.ext same)

/-- In (a << suffix) + a both executions concatenate the same updated
    receiver with a second read. That read may now see a fresh string. -/
theorem append_argument (value suffix : String) (heap : Heap) (nonempty : suffix ≠ "") :
    (observe (shared value suffix heap)).map ((value ++ suffix) ++ ·) ≠
    (observe (duplicated value suffix heap)).map ((value ++ suffix) ++ ·) := by
  intro h
  rw [shared_value, duplicated_value] at h
  have same := congrArg String.data (Option.some.inj h)
  simp [String.data_append] at same
  exact nonempty (String.ext same)

/-- Two evaluations may come from one syntactic read inside an iterator. -/
def pair (env : String → Ref) (e : Expr) (heap : Heap) : Result Heap Unit (Ref × Ref) :=
  step (eval model env heap e) fun a state =>
    step (eval model env state e) fun b finalState => (.ok (a, b), finalState)

theorem identity (value : String) (heap : Heap) :
    (step (eval model emptyEnv heap (.atom (.str value))) fun ref state =>
      pair (bind emptyEnv "text" ref) (.read "text") state) =
        (.ok (heap.length, heap.length), heap ++ [value]) ∧
    pair emptyEnv (.atom (.str value)) heap =
        (.ok (heap.length, heap.length + 1), heap ++ [value, value]) := by
  simp [pair, eval, step, model, allocate, Receiver.bind]

end Allocation
