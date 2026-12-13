/-!
Inserting one line above `def pick` moves the diagnostic line by one
and leaves the printed return. An inventory that keeps the old line,
while the role value stays, is not the measurement.
-/
namespace MismatchShift

inductive Verdict where
  | kept
  | role
  | stale
  | returned
  deriving DecidableEq, Repr

def judge (before after : Nat) (printed expected roleValue gotRole : String) : Verdict :=
  if roleValue != gotRole then
    .role
  else if before == after then
    .stale
  else if printed != expected then
    .returned
  else
    .kept

theorem one_step (n : Nat) : n + 1 ≠ n := by
  omega

theorem string_shifts :
    judge 6 (6 + 1) "::String" "::String" "same" "same" = .kept := by decide

theorem symbol_shifts :
    judge 6 (6 + 1) "::Symbol" "::Symbol" "same" "same" = .kept := by decide

theorem stale_string :
    judge 6 6 "::String" "::String" "same" "same" = .stale := by decide

structure Spot where
  line : Nat
  startColumn : Nat
  endColumn : Nat
  deriving DecidableEq, Repr

def before : Spot := ⟨6, 6, 10⟩

def after : Spot := ⟨7, 6, 10⟩

theorem columns_stay :
    before.startColumn = after.startColumn ∧ before.endColumn = after.endColumn := by decide

theorem line_moves : before.line + 1 = after.line := by decide

end MismatchShift
