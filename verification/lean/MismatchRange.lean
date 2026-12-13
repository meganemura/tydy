/-!
Scarp places `MethodBodyTypeMismatch` on the method name in
`def pick`. The call that carries the comment is a different span.
An inventory that treats the diagnostic span as that call, while
the role value stays, is not the measurement.
-/
namespace MismatchRange

structure Place where
  line : Nat
  startColumn : Nat
  endColumn : Nat
  deriving DecidableEq, Repr

inductive Verdict where
  | elsewhere
  | role
  | onDefinition
  deriving DecidableEq, Repr

/-- `claimed` is the span an inventory says is the call. -/
def judge (diagnostic claimed : Place) (roleValue gotRole : String) : Verdict :=
  if roleValue != gotRole then
    .role
  else if diagnostic == claimed then
    .onDefinition
  else
    .elsewhere

def definitionPlace : Place := ⟨6, 6, 10⟩

def callPlace : Place := ⟨11, 4, 15⟩

theorem definition_is_not_call :
    judge definitionPlace callPlace "same" "same" = .elsewhere := by decide

theorem reading_definition_as_call :
    judge definitionPlace definitionPlace "same" "same" = .onDefinition := by decide

theorem distinct_place (diagnostic claimed : Place) (role : String)
    (diff : diagnostic ≠ claimed) :
    judge diagnostic claimed role role = .elsewhere := by
  simp only [judge]
  have : (diagnostic == claimed) = false := by
    simpa [beq_eq_false_iff_ne] using diff
  simp [this]

theorem role_first (diagnostic claimed : Place) (roleValue gotRole : String)
    (diff : roleValue ≠ gotRole) :
    judge diagnostic claimed roleValue gotRole = .role := by
  simp only [judge]
  have : (roleValue != gotRole) = true := by
    simpa [bne_iff_ne] using diff
  simp [this]

end MismatchRange
