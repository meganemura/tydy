/-!
`OTHER` is declared below `RATE`. Moving `RATE` into the class above
inserts a line, and inlining `RATE` removes one. Either edit changes
the line `const_source_location(:OTHER)` reports. The value does not.
Keeping the old line after that edit is not the measurement.
-/
namespace SiblingLine

inductive Verdict where
  | kept
  | shifted
  | value
  deriving DecidableEq, Repr

def judge (before after value got : Nat) : Verdict :=
  if value != got then
    .value
  else if before != after then
    .shifted
  else
    .kept

theorem changed_line (before after value : Nat) (diff : before ≠ after) :
    judge before after value value = .shifted := by
  simp only [judge]
  have moved : (before != after) = true := by
    simpa [bne_iff_ne] using diff
  simp [moved]

theorem move_shifts : judge 5 6 7 7 = .shifted := by decide

theorem inline_shifts : judge 5 4 7 7 = .shifted := by decide

theorem same_line : judge 5 5 7 7 = .kept := by decide

theorem move_delta : 5 + 1 = 6 := by decide

theorem inline_delta : 5 - 1 = 4 := by decide

end SiblingLine
