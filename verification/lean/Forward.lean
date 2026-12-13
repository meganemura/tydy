import Coverage

namespace Rename.Forward

/-- A variable reads the one integer formal in scope. A constant ignores it. -/
inductive Expr where
  | read (name : String)
  | literal (value : Int)
  deriving DecidableEq

structure Binding where
  formal : String
  expr : Expr

def Binding.eval (b : Binding) (input : Int) : Option Int :=
  match b.expr with
  | .read name => if name = b.formal then some input else none
  | .literal value => some value

/-- A direct site and one selected method, each with its own scope. -/
structure Program where
  site : String
  target : BodyId
  argument : Binding
  body : Binding

def selected (methods : Frame → List String) (p : Path) (name : String) (prog : Program) : Bool :=
  prog.site == p.site && prog.target.2 == name &&
    lookup methods name p.chain == some prog.target.1

def run (methods : Frame → List String) (p : Path) (name : String)
    (prog : Program) (input : Int) : Option Int :=
  if selected methods p name prog then (prog.argument.eval input).bind prog.body.eval
  else none

def forwards (methods : Frame → List String) (p : Path) (name : String) (prog : Program) : Bool :=
  selected methods p name prog &&
    decide (prog.argument.expr = .read prog.argument.formal) &&
    decide (prog.body.expr = .read prog.body.formal)

theorem forwards_identity {methods p name prog} (h : forwards methods p name prog = true)
    (input : Int) : prog.argument.eval input = some input ∧
      run methods p name prog input = some input := by
  simp [forwards] at h
  obtain ⟨⟨hit, arg⟩, body⟩ := h
  simp [run, hit, Binding.eval, arg, body]

def check (b : Batch) (before after : Program) : Bool :=
  checkCoverage b && b.paths.all fun p =>
    forwards Frame.before p b.oldName before && forwards Frame.after p b.newName after

/-- The same validated path works for every integer input. -/
theorem preserves (b : Batch) (before after : Program) (ok : check b before after = true)
    (e : Entry) (required : e ∈ b.inventory) :
    ∃ p ∈ b.paths, p.entry = e ∧ ∀ input : Int,
      (before.argument.eval input = some input ∧ run Frame.before p b.oldName before input = some input) ∧
      (after.argument.eval input = some input ∧ run Frame.after p b.newName after input = some input) := by
  simp [check] at ok
  obtain ⟨_, p, hp, key, _⟩ := checkCoverage_preserves_body b ok.1 e required
  obtain ⟨old, new⟩ := ok.2 p hp
  exact ⟨p, hp, key, fun input => ⟨forwards_identity old input, forwards_identity new input⟩⟩

end Rename.Forward
