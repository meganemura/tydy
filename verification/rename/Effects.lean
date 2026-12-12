import Coverage

namespace Rename.Effects

abbrev Log := List String

/-- An argument appends zero or more symbols, then yields an integer. -/
inductive Expr where
  | literal (n : Int)
  | emit (label : String) (rest : Expr)

def Expr.eval : Expr → Log → Int × Log
  | .literal n, log => (n, log)
  | .emit label rest, log => rest.eval (log ++ [label])

/-- Static observations are computed independently of the stateful run. -/
def Expr.value : Expr → Int
  | .literal n => n
  | .emit _ rest => rest.value

def Expr.labels : Expr → Log
  | .literal _ => []
  | .emit label rest => label :: rest.labels

theorem eval_eq (e : Expr) (log : Log) : e.eval log = (e.value, log ++ e.labels) := by
  induction e generalizing log with
  | literal => simp [Expr.eval, Expr.value, Expr.labels]
  | emit _ _ ih => simp [Expr.eval, Expr.value, Expr.labels, ih]

structure Program where
  site : String
  target : BodyId
  first : Expr
  second : Expr

/-- The fixture's body returns its first parameter. Keep both argument
    values observable as well as the result and final log. -/
structure Observation where
  arguments : Int × Int
  result : Int
  log : Log
  deriving DecidableEq

def summary (prog : Program) : Observation :=
  ⟨(prog.first.value, prog.second.value), prog.first.value, prog.first.labels ++ prog.second.labels⟩

def selected (methods : Frame → List String) (p : Path) (name : String) (prog : Program) : Bool :=
  prog.site == p.site && prog.target.2 == name &&
    lookup methods name p.chain == some prog.target.1

def run (methods : Frame → List String) (p : Path) (name : String)
    (prog : Program) (initial : Log) : Option Observation :=
  let (x, log) := prog.first.eval initial
  let (y, finalLog) := prog.second.eval log
  if selected methods p name prog then some ⟨(x, y), x, finalLog⟩ else none

theorem run_eq {methods p name prog} (hit : selected methods p name prog = true)
    (initial : Log) : run methods p name prog initial =
      some { summary prog with log := initial ++ (summary prog).log } := by
  simp [run, hit, eval_eq, summary]

def check (b : Batch) (before after : Program) : Bool :=
  checkCoverage b && decide (summary before = summary after) &&
    b.paths.all fun p =>
      selected Frame.before p b.oldName before && selected Frame.after p b.newName after

/-- For every initial log, both executions terminate with the same
    arguments, result and effects in order. -/
theorem preserves (b : Batch) (before after : Program) (ok : check b before after = true)
    (e : Entry) (required : e ∈ b.inventory) :
    ∃ p ∈ b.paths, p.entry = e ∧ ∀ initial, ∃ obs,
      run Frame.before p b.oldName before initial = some obs ∧
      run Frame.after p b.newName after initial = some obs := by
  simp [check] at ok
  obtain ⟨⟨covered, same⟩, hits⟩ := ok
  obtain ⟨_, p, hp, key, _⟩ := checkCoverage_preserves_body b covered e required
  obtain ⟨old, new⟩ := hits p hp
  refine ⟨p, hp, key, fun initial => ⟨_, run_eq old initial, ?_⟩⟩
  rw [run_eq new, same]

end Rename.Effects
