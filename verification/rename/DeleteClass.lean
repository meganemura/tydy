import ConstantMetadata
import SignatureBytes

/-!
A class may reopen more than once. Two line cuts can both include a
shared separator. All indices refer to the original UTF-8 bytes.
-/
namespace DeleteClass
open SignatureBytes ReaderMetadata

/-- Deleting the right interval first, then using the old left cut,
    drops the separator's byte count from the surviving suffix,
    capped at the length of that suffix. -/
theorem duplicate (first separator second survivor : String) :
    let src := first ++ (separator ++ second) ++ survivor
    let right := replace (bytes src) (offset src first.length)
      (offset src (first ++ (separator ++ second)).length) ""
    replace right 0 (bytes (first ++ separator)).length "" =
      (bytes survivor).drop (bytes separator).length := by
  dsimp only
  rw [splice]
  have empty : bytes "" = [] := rfl
  simp [replace, encode, empty]

/-- Cutting once through the later endpoint keeps the entire suffix. -/
theorem merged (first separator second survivor : String) :
    let src := first ++ (separator ++ second) ++ survivor
    replace (bytes src) 0 (max (bytes (first ++ separator)).length
      (bytes (first ++ (separator ++ second))).length) "" = bytes survivor := by
  have empty : bytes "" = [] := rfl
  dsimp only
  rw [Nat.max_eq_right (by simp [encode])]
  rw [encode]
  simp [replace, empty]

/-- All openings of the removed class disappear. Existing declarations
    keep the same ownership even with more than one opening. -/
theorem remaining (gone : String) (before after : List Member)
    (ok : after = others gone before) (name : String) :
    selected name after = if name = gone then [] else selected name before := by
  subst after
  split
  next eq =>
    subst name
    simp [selected, others, List.filter_filter, List.filter_eq_nil_iff]
  next ne => exact selected_others gone name before ne

end DeleteClass
