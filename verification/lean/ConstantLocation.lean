/-!
`Module#const_source_location` reports the file and line of the declaration
that its lookup selects. The validator does not trust the extractor's claim
about that declaration: it recomputes the selection from the lookup order and
the declaration inventory, derives the line from the file bytes, and requires
CRuby's observation to name the same position on both sides of the edit.
-/
namespace ConstantLocation

structure Decl where
  owner : String
  name : String
  file : String
  /-- Byte offset of the constant's name token. -/
  offset : Nat
deriving DecidableEq, Repr

def lineAt (bytes : List UInt8) (offset : Nat) : Nat :=
  ((bytes.take offset).filter (· == 10)).length + 1

/-- The first owner in the lookup order that declares the name. -/
def select (order : List String) (name : String) (inventory : List Decl) : Option Decl :=
  order.findSome? fun owner => inventory.find? fun d => d.owner == owner && d.name == name

def position (files : String → List UInt8) (d : Decl) : String × Nat :=
  (d.file, lineAt (files d.file) d.offset)

/-- What the model says the query reports for one program. -/
def observe (order : List String) (name : String) (inventory : List Decl)
    (files : String → List UInt8) : Option (String × Nat) :=
  (select order name inventory).map (position files)

/-- One program: its inventory and bytes, the declaration the extractor says
    was selected, and the position CRuby reported (`none` when the
    observation is missing). -/
structure Side where
  inventory : List Decl
  files : String → List UInt8
  chosen : Decl
  observed : Option (String × Nat)

/-- Each owner in the order declares the name at most once, so a reopening or
    a duplicate cannot hide behind the first match. -/
def unique (order : List String) (name : String) (inventory : List Decl) : Bool :=
  order.all fun owner => (inventory.filter fun d => d.owner == owner && d.name == name).length ≤ 1

def agrees (order : List String) (name : String) (s : Side) : Bool :=
  unique order name s.inventory && select order name s.inventory == some s.chosen &&
    s.observed == some (position s.files s.chosen)

def check (order : List String) (name : String) (before after : Side) : Bool :=
  agrees order name before && agrees order name after &&
    before.chosen.owner == after.chosen.owner &&
    position before.files before.chosen == position after.files after.chosen

theorem agrees_observe {order : List String} {name : String} {s : Side}
    (ok : agrees order name s = true) :
    observe order name s.inventory s.files = s.observed := by
  simp only [agrees, Bool.and_eq_true, beq_iff_eq] at ok
  simp [observe, ok.1.2, ok.2]

/-- An accepted edit keeps what CRuby reports, and the model predicts both
    observations from the inventories and bytes alone. -/
theorem preserved (order : List String) (name : String) (before after : Side)
    (ok : check order name before after = true) :
    before.observed = after.observed ∧
      observe order name before.inventory before.files = before.observed ∧
      observe order name after.inventory after.files = after.observed := by
  simp only [check, Bool.and_eq_true, beq_iff_eq] at ok
  obtain ⟨⟨⟨b, a⟩, _⟩, same⟩ := ok
  refine ⟨?_, agrees_observe b, agrees_observe a⟩
  have hb := b
  have ha := a
  simp only [agrees, Bool.and_eq_true, beq_iff_eq] at hb ha
  rw [hb.2, ha.2, same]

/-- A declaration other than the one the lookup selects is rejected, even
    when it has the observed position. -/
theorem wrong_choice (order : List String) (name : String) (s : Side)
    (other : select order name s.inventory ≠ some s.chosen) : agrees order name s = false := by
  simp [agrees, other]

theorem missing (order : List String) (name : String) (s : Side)
    (none : s.observed = Option.none) : agrees order name s = false := by
  simp [agrees, none]

theorem moved (order : List String) (name : String) (before after : Side)
    (shifted : position before.files before.chosen ≠ position after.files after.chosen) :
    check order name before after = false := by
  simp [check, shifted]

/-- One inherited step: when the receiver declares nothing of that name,
    lookup from the receiver selects the superclass's declaration. -/
theorem inherited_step (child parent name : String) (inventory : List Decl)
    (none : ∀ d ∈ inventory, d.owner = child → d.name ≠ name) :
    select [child, parent] name inventory = select [parent] name inventory := by
  have : inventory.find? (fun d => d.owner == child && d.name == name) = Option.none := by
    rw [List.find?_eq_none]
    intro d mem
    by_cases h : d.owner = child
    · simp [h, none d mem h]
    · simp [h]
  simp [select, List.findSome?, this]

/-- When the receiver declares the name itself, inherited lookup selects
    the receiver's declaration regardless of any later ancestors. -/
theorem receiver_direct (child : String) (rest : List String) (name : String)
    (inventory : List Decl) (d : Decl)
    (found : inventory.find? (fun entry => entry.owner == child && entry.name == name) = some d) :
    select (child :: rest) name inventory = some d := by
  simp [select, List.findSome?, found]

/-- Any finite prefix of classes without a declaration for `name` is skipped
    to the first remaining ancestor in the lookup order. -/
theorem skip_absent_prefix (prefix_ rest : List String) (name : String) (inventory : List Decl)
    (none : ∀ owner ∈ prefix_, ∀ d ∈ inventory, d.owner = owner → d.name ≠ name) :
    select (prefix_ ++ rest) name inventory = select rest name inventory := by
  induction prefix_ with
  | nil => rfl
  | cons head tail ih =>
    have hhead : inventory.find? (fun d => d.owner == head && d.name == name) = Option.none := by
      rw [List.find?_eq_none]
      intro d mem
      by_cases h : d.owner = head
      · simp [h, none head (List.mem_cons_self ..) d mem h]
      · simp [h]
    have htail : ∀ owner ∈ tail, ∀ d ∈ inventory, d.owner = owner → d.name ≠ name :=
      fun owner mem => none owner (List.mem_cons_of_mem head mem)
    change List.findSome? (fun owner => inventory.find? fun d => d.owner == owner && d.name == name)
        (head :: (tail ++ rest)) = select rest name inventory
    simp only [List.findSome?_cons, hhead]
    exact ih htail

/-- Editing another file leaves the derived position of a declaration in an
    unchanged file invariant. -/
theorem other_file_preserves_position (before after : String → List UInt8) (d : Decl)
    (same : before d.file = after d.file) :
    position before d = position after d := by
  simp [position, same]

/-- Qualified nested lookup (`::A::B`) and top-level lookup (`::B`) observe
    distinct locations whenever their declarations sit at different lines,
    explaining why lexical `B` under an enclosing namespace cannot be conflated
    with `::B`. -/
theorem lexical_shadow_diverges (outerDecl topDecl : Decl) (files : String → List UInt8)
    (hOuter : outerDecl.owner = "::A::B" ∧ outerDecl.name = "MARKER")
    (hTop : topDecl.owner = "::B" ∧ topDecl.name = "MARKER")
    (hDiff : position files outerDecl ≠ position files topDecl) :
    observe ["::A::B"] "MARKER" [topDecl, outerDecl] files ≠
      observe ["::B"] "MARKER" [topDecl, outerDecl] files := by
  rcases hOuter with ⟨ho, hno⟩
  rcases hTop with ⟨ht, hnt⟩
  simp [observe, select, List.findSome?, List.find?, ho, hno, ht, hnt, hDiff]

end ConstantLocation
