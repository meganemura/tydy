import EarlySymbol

/-!
Steep reports an unknown namespace at one of three tokens in a
one-line RBS alias declaration. Offsets count Unicode scalar values.
The RBS parser and the conversion of runtime observations are trusted.
-/
namespace DiagnosticRange

inductive Key where
  | keyword | name | eq
  deriving DecidableEq

structure Alias where
  file : String
  leading : String
  parent : String
  localName : String
  typeText : String

def fullName (a : Alias) := a.parent ++ "::" ++ a.localName

def source (a : Alias) := a.leading ++ "type " ++ fullName a ++ " = " ++ a.typeText ++ "\n"

structure Span where
  start : Nat
  stop : Nat
  deriving DecidableEq

def span (a : Alias) : Key → Span
  | .keyword => ⟨a.leading.length, a.leading.length + 4⟩
  | .name => ⟨a.leading.length + 5, a.leading.length + 5 + (fullName a).length⟩
  | .eq => ⟨a.leading.length + 6 + (fullName a).length, a.leading.length + 7 + (fullName a).length⟩

structure Observation where
  file : String
  code : String
  message : String
  range : Span
  deriving DecidableEq

def messageMatches (a : Alias) (d : Observation) : Bool :=
  decide (d.code = "RBS::UnknownTypeName" ∧ d.message = "Cannot find type `::" ++ a.parent ++ "`")

def atName (a : Alias) (d : Observation) : Bool :=
  decide (d.file = a.file ∧ d.range = span a .name)

def consistent (a : Alias) (text : String) (key : Key) (d : Observation) : Bool :=
  decide (text = source a ∧ messageMatches a d = true ∧ d.file = a.file ∧ d.range = span a key)

theorem distinct (a : Alias) (k : Key) : span a k = span a .name ↔ k = .name := by
  cases k <;> simp [span] <;> omega

/-- A diagnostic can agree on both code and message while pointing at
    another valid token. Check the supplied observations independently. -/
theorem location_iff (a : Alias) (text : String) (k : Key) (d : Observation)
    (checked : consistent a text k d = true) :
    messageMatches a d = true ∧ (atName a d = true ↔ k = .name) := by
  obtain ⟨_, same, file, position⟩ := of_decide_eq_true checked
  exact ⟨same, by simp [atName, file, position, distinct]⟩

theorem unchanged (a : Alias) (text : String) (before after : Observation)
    (left : consistent a text .name before = true) (right : consistent a text .name after = true) :
    before = after := by
  cases before
  cases after
  simp [consistent, messageMatches] at left right
  simp_all

end DiagnosticRange
