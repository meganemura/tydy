import Coverage

namespace Rename.Effects

abbrev Log := List String

inductive ErrorClass where
  | argumentError
  | runtimeError
  deriving DecidableEq

inductive Result where
  | value (n : Int)
  | raised (error : ErrorClass)
  deriving DecidableEq

/-- An argument appends zero or more symbols, then returns or raises. -/
inductive Expr where
  | literal (n : Int)
  | fail (error : ErrorClass)
  | emit (label : String) (rest : Expr)

def Expr.eval : Expr → Log → Result × Log
  | .literal n, log => (.value n, log)
  | .fail error, log => (.raised error, log)
  | .emit label rest, log => rest.eval (log ++ [label])

/-- Static observations are computed independently of the stateful run. -/
def Expr.value : Expr → Result
  | .literal n => .value n
  | .fail error => .raised error
  | .emit _ rest => rest.value

def Expr.labels : Expr → Log
  | .literal _ | .fail _ => []
  | .emit label rest => label :: rest.labels

theorem eval_eq (e : Expr) (log : Log) : e.eval log = (e.value, log ++ e.labels) := by
  induction e generalizing log with
  | literal | fail => simp [Expr.eval, Expr.value, Expr.labels]
  | emit _ _ ih => simp [Expr.eval, Expr.value, Expr.labels, ih]

structure Program where
  site : String
  target : BodyId
  first : Expr
  second : Expr

/-- The arguments record entry into the callee. No entry is possible
    after either argument raises. The callee returns its first parameter. -/
structure Observation where
  arguments : Option (Int × Int)
  result : Result
  log : Log
  deriving DecidableEq

def summary (prog : Program) : Observation :=
  let both := prog.first.labels ++ prog.second.labels
  match prog.first.value, prog.second.value with
  | .raised error, _ => ⟨none, .raised error, prog.first.labels⟩
  | .value _, .raised error => ⟨none, .raised error, both⟩
  | .value x, .value y => ⟨some (x, y), .value x, both⟩

def selected (methods : Frame → List String) (p : Path) (name : String) (prog : Program) : Bool :=
  prog.site == p.site && prog.target.2 == name &&
    lookup methods name p.chain == some prog.target.1

def run (methods : Frame → List String) (p : Path) (name : String)
    (prog : Program) (initial : Log) : Option Observation :=
  match prog.first.eval initial with
  | (.raised error, log) => some ⟨none, .raised error, log⟩
  | (.value x, log) =>
    match prog.second.eval log with
    | (.raised error, finalLog) => some ⟨none, .raised error, finalLog⟩
    | (.value y, finalLog) =>
      if selected methods p name prog then some ⟨some (x, y), .value x, finalLog⟩ else none

/-- This equation does not depend on the second expression or lookup. -/
theorem first_raises (methods p name) (prog : Program) (initial error log)
    (h : prog.first.eval initial = (.raised error, log)) :
    run methods p name prog initial = some ⟨none, .raised error, log⟩ := by
  simp [run, h]

theorem run_eq {methods p name prog} (hit : selected methods p name prog = true)
    (initial : Log) : run methods p name prog initial =
      some { summary prog with log := initial ++ (summary prog).log } := by
  cases first : prog.first.value <;> cases second : prog.second.value <;>
    simp [run, hit, eval_eq, summary, first, second]

def check (b : Batch) (before after : Program) : Bool :=
  checkCoverage b && decide (summary before = summary after) &&
    b.paths.all fun p =>
      selected Frame.before p b.oldName before && selected Frame.after p b.newName after

/-- For every initial log, both executions terminate with the same
    entry status, result or exception, and effects in order. -/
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
