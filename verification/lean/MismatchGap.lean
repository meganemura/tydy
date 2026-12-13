/-! A blank line after `def pick` and before the call leaves the
body mismatch on line 6 and moves the call. Giving the mismatch
line 7, while the role value stays, is not the measurement.
-/
namespace MismatchGap

inductive Verdict where
  | stayed
  | role
  | moved
  deriving DecidableEq, Repr

/-- `claimed` is the line an inventory gives the mismatch after the blank line. -/
def judge (measured claimed : Nat) (roleValue gotRole : String) : Verdict :=
  if roleValue != gotRole then
    .role
  else if measured == claimed then
    .stayed
  else
    .moved

def diagnosticLine : Nat := 6

def movedLine : Nat := 7

def callBefore : Nat := 11

def callAfter : Nat := 12

theorem diagnostic_stays :
    judge diagnosticLine diagnosticLine "same" "same" = .stayed := by
  decide

theorem reading_a_move :
    judge diagnosticLine movedLine "same" "same" = .moved := by
  decide

theorem moved_line (measured claimed : Nat) (role : String)
    (diff : measured ≠ claimed) :
    judge measured claimed role role = .moved := by
  simp only [judge]
  have : (measured == claimed) = false := by
    simpa [beq_eq_false_iff_ne] using diff
  simp [this]

theorem role_first (measured claimed : Nat) (roleValue gotRole : String)
    (diff : roleValue ≠ gotRole) :
    judge measured claimed roleValue gotRole = .role := by
  simp only [judge]
  have : (roleValue != gotRole) = true := by
    simpa [bne_iff_ne] using diff
  simp [this]

theorem call_moves : callBefore + 1 = callAfter := by
  decide

theorem not_the_call : diagnosticLine ≠ callAfter := by
  decide

end MismatchGap
