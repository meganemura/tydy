/-!
RBS indexes characters. Constant edits replace byte intervals. The
pieces describe an agreed complete line cut, including any attached
comments, with an optional insertion earlier in the same file.
-/
namespace SignatureBytes

def bytes (s : String) : List UInt8 := s.toUTF8.data.toList

theorem encode (a b : String) : bytes (a ++ b) = bytes a ++ bytes b := by
  simp [bytes, String.toUTF8, List.flatMap_append]

@[simp] theorem bytes_empty : bytes "" = [] := by
  simp [bytes]

def offset (text : String) (chars : Nat) : Nat :=
  (bytes (String.ofList (text.toList.take chars))).length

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

/-- The gap belongs to the unedited text preceding each edit. -/
structure Edit where
  gap : String
  original : String
  replacement : String

def render (select : Edit → String) (tail : String) : List Edit → String
  | [] => tail
  | e :: es => e.gap ++ select e ++ render select tail es

/-- Offsets refer to the original file. Replacing from right to
    left keeps earlier byte positions valid. -/
def write : List Edit → Nat → List UInt8 → List UInt8
  | [], _, input => input
  | e :: es, pos, input =>
    let start := pos + (bytes e.gap).length
    let stop := start + (bytes e.original).length
    replace (write es stop input) start stop e.replacement

theorem write_exact (edits : List Edit) (head tail : String) :
    write edits (bytes head).length (bytes (head ++ render Edit.original tail edits)) =
      bytes (head ++ render Edit.replacement tail edits) := by
  induction edits generalizing head with
  | nil => rfl
  | cons e es ih =>
    have next := ih (head ++ e.gap ++ e.original)
    have one := splice (head ++ e.gap) e.original (render Edit.replacement tail es) e.replacement
    dsimp only at one
    rw [split, String.append_assoc, split] at one
    simp only [write, render, encode, List.length_append, List.append_assoc, Nat.add_assoc] at next one ⊢
    rw [next]
    exact one

/-- Keep complete observed files in bounded chunks so the certificate
    can compare exact contents without a large string equality reduction. -/
structure Layout where
  header : List String
  declaration : String
  gap : List String
  reference : String
  tail : List String
deriving DecidableEq

def Layout.text (layout : Layout) : String :=
  String.join layout.header ++ layout.declaration ++
    (String.join layout.gap ++ layout.reference ++ String.join layout.tail)

def Layout.edits (layout : Layout) (declaration reference : String) : List Edit :=
  [⟨String.join layout.header, layout.declaration, declaration⟩,
    ⟨String.join layout.gap, layout.reference, reference⟩]

theorem Layout.write_stable (layout : Layout) (declaration reference : String) :
    write (layout.edits declaration reference) 0 (bytes layout.text) =
      bytes ({ layout with declaration := declaration, reference := reference } : Layout).text := by
  simpa [Layout.edits, Layout.text, render] using
    write_exact (layout.edits declaration reference) "" (String.join layout.tail)

end SignatureBytes
