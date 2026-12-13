import CliConstructor

/-!
Two Diff constants exposed by the RBS entry point. The input reports
two snapshots and a short list of relevant, ordered load events.
This models direct constant reads. An unresolved read may have effects.
-/
namespace CliStartup

inductive Owner where
  | rbs | cli
  deriving DecidableEq

structure Site where
  file : String
  line : Nat
  deriving DecidableEq

inductive Slot where
  | missing
  | pending (atSite : Site) (feature : String)
  | loaded (atSite : Site)
  deriving DecidableEq

structure Frame where
  payload : Slot
  driver : Slot
  deriving DecidableEq

structure Event where
  owner : Owner
  slot : Slot

def install (f : Frame) (e : Event) : Frame :=
  match e.owner with
  | .rbs => { f with payload := e.slot }
  | .cli => { f with driver := e.slot }

def boot (events : List Event) : Frame :=
  events.foldl install ⟨.missing, .missing⟩

-- Forcing a pending driver loads exactly its registered feature.
def force (f : Frame) (feature : String) (e : Event) : Frame :=
  match f.driver with
  | .pending _ name => if name = feature then install f e else f
  | _ => f

structure Input where
  events : List Event
  feature : String
  definition : Event
  before : Frame
  after : Frame
  qualified : Bool
  clearNesting : Bool

def payload : Site := ⟨"lib/rbs/diff.rb", 4⟩
def registration : Site := ⟨"lib/rbs/cli.rb", 11⟩
def driver : Site := ⟨"lib/rbs/cli/diff.rb", 5⟩

def resolve (i : Input) : Slot :=
  if !i.clearNesting then .missing else if i.qualified then i.after.payload else i.after.driver

def check (i : Input) : Bool := decide (
  boot i.events = i.before ∧
  i.before = ⟨.loaded payload, .pending registration "rbs/cli/diff"⟩ ∧
  force i.before i.feature i.definition = i.after ∧
  i.after = ⟨.loaded payload, .loaded driver⟩ ∧ resolve i = .loaded payload)

variable (i : Input)

theorem sources (ok : check i = true) :
    (boot i.events).payload = .loaded payload ∧
    (boot i.events).driver = .pending registration "rbs/cli/diff" ∧
    i.feature = "rbs/cli/diff" ∧ i.definition.owner = .cli ∧
    i.qualified = true ∧ i.clearNesting = true ∧ resolve i = .loaded payload := by
  obtain ⟨first, before, load, after, ready⟩ := of_decide_eq_true ok
  rw [before, after] at load
  have ref := ready
  rw [resolve, after] at ref
  simp [force, install, payload, driver] at load
  cases h : i.qualified <;> cases c : i.clearNesting <;>
    simp [h, c, payload, driver] at ref
  simp [first, before, ready]
  split at load
  · cases owner : i.definition.owner <;> simp_all
  · contradiction

open Receiver
variable {V S E : Type}

/-- Only loaded bindings have direct semantics. A pending or missing
    binding delegates to the ambient machinery and may raise or mutate. -/
def read (slot : Slot) (value : Site → V) (fallback : S → Result S E V) (s : S) : Result S E V :=
  match slot with
  | .loaded site => (.ok (value site), s)
  | _ => fallback s

theorem initial (ok : check i = true) (value : Site → V) (fallback : S → Result S E V) (s : S) :
    read (resolve i) value fallback s = (.ok (value payload), s) := by
  rw [(sources i ok).2.2.2.2.2.2]
  rfl

/-- Use the startup fact at just the first read. The remaining condition
    concerns the later state and is not implied by the snapshots. -/
theorem remaining (ok : check i = true) (value : Site → V) (fallback : S → Result S E V)
    (m : Model V S E) (env : String → V) (s : S) (lookup : S → V)
    (start : m.atom (.const "RBS::Diff") s = read (resolve i) value fallback s)
    (pureRead : CliConstructor.PureLookup m lookup) :
    CliConstructor.Stable m env s lookup ↔
      ∀ v t, eval m env s CliConstructor.compute = (.ok v, t) → lookup t = value payload := by
  rw [pureRead s, initial i ok] at start
  simp only [Prod.mk.injEq, Except.ok.injEq, and_true] at start
  simp [CliConstructor.Stable, start, eq_comm]

end CliStartup
