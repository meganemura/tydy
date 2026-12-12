/-!
RBS indexes characters. Constant edits replace byte intervals. The
pieces describe an agreed complete line cut, including any attached
comments, with an optional insertion earlier in the same file.
-/
namespace SignatureBytes

def bytes (s : String) : List UInt8 := s.toUTF8.data.toList

theorem encode (a b : String) : bytes (a ++ b) = bytes a ++ bytes b := by
  simp [bytes, String.toUTF8, List.flatMap_append]

def offset (text : String) (chars : Nat) : Nat :=
  (bytes (String.mk (text.data.take chars))).length

theorem split (a b : String) : offset (a ++ b) a.length = (bytes a).length := by
  simp [offset, String.length]

def replace (text : List UInt8) (start stop : Nat) (content : String) : List UInt8 :=
  text.take start ++ bytes content ++ text.drop stop

theorem splice (a cut b content : String) :
    let source := a ++ cut ++ b
    replace (bytes source) (offset source a.length)
      (offset source (a ++ cut).length) content = bytes (a ++ content ++ b) := by
  dsimp only
  rw [split, String.append_assoc, split, ← String.append_assoc, encode]
  simp [replace, encode]

/-- Remove first so that the earlier insertion point stays valid. The
    intervening text and both outside portions keep their exact bytes. -/
theorem move (a middle cut b content : String) :
    let source := a ++ middle ++ cut ++ b
    let pos := offset source a.length
    let removed := replace (bytes source) (offset source (a ++ middle).length)
      (offset source (a ++ middle ++ cut).length) ""
    replace removed pos pos content = bytes (a ++ content ++ middle ++ b) := by
  dsimp only
  rw [splice]
  simpa [String.append_assoc, split] using splice a "" (middle ++ b) content

end SignatureBytes
