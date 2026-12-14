import SignatureBytes

/-!
Prism identifies comment markers. Replace each continuation
marker with one space before parsing the annotation. The chunks
between markers, including newlines and indentation, stay intact.
-/
namespace Continuation
open SignatureBytes

def join (marker : String) (chunks : List String) (tail : String) : String :=
  chunks.foldr (fun text rest => text ++ marker ++ rest) tail

theorem aligned (chunks : List String) (tail : String) :
    (bytes (join "#" chunks tail)).length =
    (bytes (join " " chunks tail)).length := by
  induction chunks with
  | nil => rfl
  | cons head rest ih =>
    have one : (bytes "#").length = (bytes " ").length := by decide
    simp only [join, List.foldr, encode, List.length_append, one] at ih ⊢
    rw [ih]

/-- The alias lies entirely within one comment. A character offset
    in the projected payload maps to the original byte interval. -/
theorem splice_alias (base : String) (chunks : List String)
    (tail cut rest projected replacement : String) :
    let orig := join "#" chunks tail
    let masked := join " " chunks tail
    let code := masked ++ cut ++ projected
    let start := (bytes base).length + offset code masked.length
    replace (bytes (base ++ orig ++ cut ++ rest)) start
      (start + (bytes cut).length) replacement =
      bytes (base ++ orig ++ replacement ++ rest) := by
  have sp := splice (base ++ join "#" chunks tail) cut rest replacement
  dsimp only at sp ⊢
  rw [split, String.append_assoc, split] at sp
  rw [String.append_assoc (s₁ := join " " chunks tail), split]
  simp only [encode, List.length_append, aligned, List.append_assoc, Nat.add_assoc] at sp ⊢
  exact sp

end Continuation
