/-!
`begin ... ensure` cleanup order and `Exception#cause` preservation.

In Ruby, an `ensure` clause runs after the `begin` body whether the body
returns normally or raises. When the body raises an exception `p` and the
`ensure` clause raises a second exception `e`, Ruby replaces the pending
exception with `e` and records `p` as `e.cause`. When a statement before
`begin` raises, `ensure` never runs and `cause` stays `nil`.

The validator recomputes the outcome, `Exception#cause`, and effect log from
the extracted step structure and requires CRuby's observation to match on
both sides of the edit.
-/
namespace EnsureCleanup

abbrev Log := List String

inductive ErrorClass where
  | primary
  | cleanup
  | step
deriving DecidableEq, Repr

structure Raised where
  error : ErrorClass
  cause : Option ErrorClass
deriving DecidableEq, Repr

inductive Outcome where
  | value (n : Int)
  | raised (ex : Raised)
deriving DecidableEq, Repr

structure Observation where
  outcome : Outcome
  log : Log
deriving DecidableEq, Repr

structure Step where
  label : String
  fail : Option ErrorClass
  value : Int
deriving DecidableEq, Repr

structure Prog where
  before : List Step
  body : List Step
  ensureSteps : List Step
deriving DecidableEq, Repr

/-- Evaluate a sequence of steps. When `pending` is `some p`, a raised
    exception records `p` as its `Exception#cause`. -/
def evalSteps (steps : List Step) (pending : Option ErrorClass) (last : Int) (log : Log) :
    Outcome × Log :=
  match steps with
  | [] => (.value last, log)
  | s :: rest =>
    let log' := log ++ [s.label]
    match s.fail with
    | some err => (.raised ⟨err, pending⟩, log')
    | none => evalSteps rest pending s.value log'

/-- Evaluate a `begin ... ensure` program from an empty log. -/
def eval (prog : Prog) : Observation :=
  match evalSteps prog.before none 0 [] with
  | (.raised ex, log) => ⟨.raised ex, log⟩
  | (.value v0, log0) =>
    match evalSteps prog.body none v0 log0 with
    | (.value v1, log1) =>
      match evalSteps prog.ensureSteps none 0 log1 with
      | (.value _, log2) => ⟨.value v1, log2⟩
      | (.raised ex, log2) => ⟨.raised ex, log2⟩
    | (.raised pendingEx, log1) =>
      match evalSteps prog.ensureSteps (some pendingEx.error) 0 log1 with
      | (.value _, log2) => ⟨.raised pendingEx, log2⟩
      | (.raised ex, log2) => ⟨.raised ex, log2⟩

structure Side where
  prog : Prog
  observed : Option Observation
deriving DecidableEq, Repr

def agrees (s : Side) : Bool :=
  s.observed == some (eval s.prog)

def check (before after : Side) : Bool :=
  agrees before && agrees after && decide (eval before.prog = eval after.prog)

/-- An accepted edit keeps CRuby's observation (return value or exception
    class, `Exception#cause`, and cleanup log), and the model predicts both
    sides from syntax alone. -/
theorem preserved (before after : Side) (ok : check before after = true) :
    before.observed = after.observed ∧
      some (eval before.prog) = before.observed ∧
      some (eval after.prog) = after.observed := by
  simp only [check, agrees, Bool.and_eq_true, beq_iff_eq, decide_eq_true_eq] at ok
  obtain ⟨⟨hb, ha⟩, same⟩ := ok
  refine ⟨?_, hb.symm, ha.symm⟩
  rw [hb, ha, same]

/-- A missing CRuby observation is rejected. -/
theorem missing_rejected (s : Side) (h : s.observed = none) : agrees s = false := by
  simp [agrees, h]

/-- A fabricated CRuby observation that disagrees with the model is rejected. -/
theorem fabricated_rejected (s : Side) (h : s.observed ≠ some (eval s.prog)) :
    agrees s = false := by
  simp [agrees, h]

/-- Raising before `begin` skips `body` and `ensureSteps`, leaving `cause = none`. -/
theorem before_raise_skips_ensure (label : String) (err : ErrorClass) (v : Int)
    (rest body ensureSteps : List Step) :
    eval ⟨⟨label, some err, v⟩ :: rest, body, ensureSteps⟩ =
      ⟨.raised ⟨err, none⟩, [label]⟩ := by
  simp [eval, evalSteps]

/-- When the body raises `p` and `ensure` raises `e`, `ensure` replaces the
    pending exception and records `p` as `Exception#cause`. -/
theorem ensure_replaces_with_cause (bLabel eLabel : String) (p e : ErrorClass) (vb ve : Int)
    (bRest eRest : List Step) :
    eval ⟨[], ⟨bLabel, some p, vb⟩ :: bRest, ⟨eLabel, some e, ve⟩ :: eRest⟩ =
      ⟨.raised ⟨e, some p⟩, [bLabel, eLabel]⟩ := by
  simp [eval, evalSteps]

/-- When the body raises `p` and `ensure` completes normally, `p` propagates
    with `cause = none` after the cleanup step runs. -/
theorem ensure_preserves_pending (bLabel eLabel : String) (p : ErrorClass) (vb ve : Int)
    (bRest : List Step) :
    eval ⟨[], ⟨bLabel, some p, vb⟩ :: bRest, [⟨eLabel, none, ve⟩]⟩ =
      ⟨.raised ⟨p, none⟩, [bLabel, eLabel]⟩ := by
  simp [eval, evalSteps]

/-- Moving a raising setup step from before `begin` into `ensure` changes
    `Exception#cause` from `none` to `some p` when the body raises `p`. -/
theorem move_before_into_ensure_changes_cause
    (prepLabel workLabel : String) (e p : ErrorClass) (vp vw : Int) (afterEnsure : List Step) :
    eval ⟨[⟨prepLabel, some e, vp⟩], [⟨workLabel, some p, vw⟩], afterEnsure⟩ ≠
      eval ⟨[], [⟨workLabel, some p, vw⟩], ⟨prepLabel, some e, vp⟩ :: afterEnsure⟩ := by
  simp [eval, evalSteps]

/-- Swapping two distinct-label succeeding cleanup steps inside `ensure`
    changes the observed cleanup log. -/
theorem swap_ensure_order_changes_log
    (workLabel s1Label s2Label : String) (p : ErrorClass) (vw v1 v2 : Int)
    (h : s1Label ≠ s2Label) :
    eval ⟨[], [⟨workLabel, some p, vw⟩], [⟨s1Label, none, v1⟩, ⟨s2Label, none, v2⟩]⟩ ≠
      eval ⟨[], [⟨workLabel, some p, vw⟩], [⟨s2Label, none, v2⟩, ⟨s1Label, none, v1⟩]⟩ := by
  simp [eval, evalSteps, h]

/-- Keeping the same step lists across an edit (such as `extract-local` /
    `inline-local` within `ensure`, or extracting the whole `begin ... ensure`
    into a helper method) preserves the observation. -/
theorem same_steps_preserved (prog : Prog) :
    check ⟨prog, some (eval prog)⟩ ⟨prog, some (eval prog)⟩ = true := by
  simp [check, agrees]

end EnsureCleanup
