/-!
`move-constant` and `inline-constant` under `const_source_location` and
`defined?(Owner::NAME)` observers.

Ordinary value reads (`Owner::NAME`) preserve their integer value when a
constant is moved to `Dest::NAME` (with reads retargeted) or inlined to its
literal. By contrast, `Owner.const_source_location(:NAME)` and
`defined?(Owner::NAME)` observe the constant's declaration metadata and
existence on `Owner`, so moving or removing the declaration changes what
CRuby reports.
-/
namespace ConstantObserver

structure Decl where
  owner : String
  name : String
  file : String
  line : Nat
  value : Int
deriving DecidableEq, Repr

inductive Query where
  | readConst (owner name : String)
  | readLiteral (value : Int)
  | sourceLocation (owner name : String)
  | definedConst (owner name : String)
  | definedLiteral
deriving DecidableEq, Repr

inductive Outcome where
  | val (n : Option Int)
  | loc (pos : Option (String × Nat))
  | tag (t : Option String)
deriving DecidableEq, Repr

def findDecl (decls : List Decl) (owner name : String) : Option Decl :=
  decls.find? fun d => d.owner == owner && d.name == name

def eval (decls : List Decl) : Query → Outcome
  | .readConst owner name =>
    .val ((findDecl decls owner name).map Decl.value)
  | .readLiteral v =>
    .val (some v)
  | .sourceLocation owner name =>
    .loc ((findDecl decls owner name).map fun d => (d.file, d.line))
  | .definedConst owner name =>
    .tag ((findDecl decls owner name).map fun _ => "constant")
  | .definedLiteral =>
    .tag (some "expression")

def evalAll (decls : List Decl) (queries : List Query) : List Outcome :=
  queries.map (eval decls)

structure Side where
  decls : List Decl
  queries : List Query
  observed : Option (List Outcome)
deriving DecidableEq, Repr

def agrees (s : Side) : Bool :=
  s.observed == some (evalAll s.decls s.queries)

def check (before after : Side) : Bool :=
  agrees before && agrees after &&
    decide (evalAll before.decls before.queries = evalAll after.decls after.queries)

/-- An accepted edit keeps CRuby's observations for every query, and the model
    predicts both sides from declarations and queries alone. -/
theorem preserved (before after : Side) (ok : check before after = true) :
    before.observed = after.observed ∧
      some (evalAll before.decls before.queries) = before.observed ∧
      some (evalAll after.decls after.queries) = after.observed := by
  simp only [check, agrees, Bool.and_eq_true, beq_iff_eq, decide_eq_true_eq] at ok
  obtain ⟨⟨hb, ha⟩, same⟩ := ok
  refine ⟨?_, hb.symm, ha.symm⟩
  rw [hb, ha, same]

theorem missing_rejected (s : Side) (h : s.observed = none) : agrees s = false := by
  simp [agrees, h]

theorem fabricated_rejected (s : Side) (h : s.observed ≠ some (evalAll s.decls s.queries)) :
    agrees s = false := by
  simp [agrees, h]

/-- Moving `owner::name` to another owner `dest` changes
    `owner.const_source_location(:name)` from `some (file, line)` to `none`. -/
theorem move_changes_source_location (owner dest name file1 file2 : String)
    (line1 line2 : Nat) (v : Int) (hne : dest ≠ owner) :
    eval [⟨owner, name, file1, line1, v⟩] (.sourceLocation owner name) ≠
      eval [⟨dest, name, file2, line2, v⟩] (.sourceLocation owner name) := by
  simp [eval, findDecl, hne]

/-- Removing `owner::name` via `inline-constant` changes
    `owner.const_source_location(:name)` from `some (file, line)` to `none`. -/
theorem inline_changes_source_location (owner name file : String) (line : Nat) (v : Int) :
    eval [⟨owner, name, file, line, v⟩] (.sourceLocation owner name) ≠
      eval [] (.sourceLocation owner name) := by
  simp [eval, findDecl]

/-- Moving `owner::name` to another owner `dest` changes `defined?(Owner::NAME)`
    from `some "constant"` to `none`. -/
theorem move_changes_defined (owner dest name file1 file2 : String)
    (line1 line2 : Nat) (v : Int) (hne : dest ≠ owner) :
    eval [⟨owner, name, file1, line1, v⟩] (.definedConst owner name) ≠
      eval [⟨dest, name, file2, line2, v⟩] (.definedConst owner name) := by
  simp [eval, findDecl, hne]

/-- Inlining `owner::name` inside `defined?` changes `some "constant"` to
    `some "expression"`. -/
theorem inline_changes_defined_to_literal (owner name file : String) (line : Nat) (v : Int) :
    eval [⟨owner, name, file, line, v⟩] (.definedConst owner name) ≠
      eval [] .definedLiteral := by
  simp [eval, findDecl]

/-- Retargeting a plain value read from `owner::name` to `dest::name` with
    the same literal value preserves the observation. -/
theorem read_preserved_by_move (owner dest name file1 file2 : String)
    (line1 line2 : Nat) (v : Int) :
    eval [⟨owner, name, file1, line1, v⟩] (.readConst owner name) =
      eval [⟨dest, name, file2, line2, v⟩] (.readConst dest name) := by
  simp [eval, findDecl]

/-- Inlining a plain value read of `owner::name` to its literal value `v`
    preserves the observation. -/
theorem read_preserved_by_inline (owner name file : String) (line : Nat) (v : Int) :
    eval [⟨owner, name, file, line, v⟩] (.readConst owner name) =
      eval [] (.readLiteral v) := by
  simp [eval, findDecl]

end ConstantObserver
