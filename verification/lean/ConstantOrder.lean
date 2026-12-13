/-! const_get walks every defining ancestor. const_source_location
skips a prepended module and still sees an included one.
-/
namespace ConstantOrder

inductive Step where
  | prepend
  | include
  | inherit
  deriving DecidableEq, Repr

structure Place where
  owner : String
  line : Nat
  step : Step
  deriving DecidableEq, Repr

inductive Verdict where
  | kept
  | conflated
  deriving DecidableEq, Repr

def constGet (places : List Place) : Option Place :=
  places.head?

def sourcePlace (places : List Place) : Option Place :=
  places.find? fun place => place.step != .prepend

def judge (observed claimed : Option Place) : Verdict :=
  if observed == claimed then .kept else .conflated

def prependChain : List Place :=
  [⟨"Mixin", 2, .prepend⟩, ⟨"Parent", 5, .inherit⟩]

def includeChain : List Place :=
  [⟨"Mixin", 2, .include⟩, ⟨"Parent", 5, .inherit⟩]

theorem prepend_splits :
    constGet prependChain ≠ sourcePlace prependChain := by
  decide

theorem include_agrees :
    constGet includeChain = sourcePlace includeChain := by
  decide

theorem conflating_prepend :
    judge (sourcePlace prependChain) (constGet prependChain) = .conflated := by
  decide

theorem include_kept :
    judge (sourcePlace includeChain) (constGet includeChain) = .kept := by
  decide

end ConstantOrder
