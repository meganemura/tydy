/-!
`[T] (Symbol) -> T` prints `"::"` plus the comment as the return.
Exchanging two comments therefore exchanges the printed returns.
The Ruby role value is not part of that print, so a record that
keeps the old return after the exchange is not the measurement.
The checker that produced the strings is outside this statement.
-/
namespace ReturnExchange

structure Site where
  comment : String
  printed : String
  deriving DecidableEq, Repr

def follows (site : Site) : Bool :=
  decide (site.printed = "::" ++ site.comment)

theorem colon_injective (left right : String)
    (h : "::" ++ left = "::" ++ right) : left = right := by
  apply String.ext
  simpa [String.data_append] using congrArg String.data h

theorem exchange_moves (left right : Site)
    (hl : follows left = true) (hr : follows right = true)
    (diff : left.comment ≠ right.comment) :
    follows { left with printed := right.printed } = false := by
  simp only [follows, decide_eq_true_eq] at hl hr
  simp only [follows, decide_eq_false_iff_not]
  intro same
  apply diff
  apply colon_injective
  rw [← hl]
  have eqPrint : left.printed = right.printed := by
    rw [hl, ← same]
  rw [eqPrint, hr]

def stringSite : Site := ⟨"String", "::String"⟩

def symbolSite : Site := ⟨"Symbol", "::Symbol"⟩

theorem follows_string : follows stringSite = true := by decide

theorem follows_symbol : follows symbolSite = true := by decide

theorem swapped_print :
    follows { stringSite with printed := symbolSite.printed } = false := by decide

structure Run where
  printed : List String
  ruby : String
  events : List String
  deriving DecidableEq, Repr

def before : Run := ⟨["::String", "::Symbol"], "same", ["same", "used", "same"]⟩

def extracted : Run := ⟨["::String", "::Symbol"], "same", ["same", "used", "same"]⟩

def exchanged : Run := ⟨["::Symbol", "::String"], "same", ["same", "used", "same"]⟩

theorem extract_keeps : before = extracted := by decide

theorem exchange_keeps_runtime :
    before.ruby = exchanged.ruby ∧ before.events = exchanged.events := by decide

theorem exchange_moves_print : before.printed ≠ exchanged.printed := by decide

end ReturnExchange
