import CliDispatch

/-!
RBS::CLI#run_diff forwards two positional values to a keyword call on
RBS::CLI::Diff. Only the successful format guard reaches public_send.
The argument sent there is an RBS::Diff, a different class.
-/
namespace CliDiff
open CliDispatch

inductive Role where
  | cli | driver | payload
  deriving DecidableEq

structure Endpoint where
  owner : Role
  name : String
  arity : Nat
  input : Role
  visible : Bool

structure Route where
  driver : Role
  keywords : List (String × Source)
  parameters : List String
  signature : List (String × Domain)
  formats : List String
  overrideFormat : Option String
  payload : Role
  endpoints : List Endpoint

def expected : List (String × Source) := [("argv", .remaining), ("library_options", .options)]

def bindKeywords (r : Route) (rest : List String) (id : Nat) :=
  r.keywords.map fun kv => (kv.1, prepare ("diff" :: rest) id kv.2)

def selected (r : Route) (format : String) := r.overrideFormat.getD format

def candidates (r : Route) (format : String) :=
  r.endpoints.filter fun e => e.owner == r.driver && e.name == "run_" ++ selected r format

def Forwarding (p : Plan) (r : Route) : Prop :=
  "diff" ∈ p.commands ∧ p.args = (.remaining, .options) ∧
  r.driver = .driver ∧ r.keywords.Perm expected ∧
  r.parameters.Perm (expected.map Prod.fst) ∧
  r.signature.Perm (expected.map fun kv => (kv.1, kv.2.domain)) ∧
  r.payload = .payload ∧ r.formats ≠ []

instance (p : Plan) (r : Route) : Decidable (Forwarding p r) := by
  unfold Forwarding
  infer_instance

def checkRoute (p : Plan) (r : Route) :=
  check p && decide (Forwarding p r) && r.formats.all fun format =>
    selected r format == format && !(candidates r format).isEmpty &&
    (candidates r format).all fun e => e.visible && e.arity == 1 && e.input == r.payload

/-- Only simple local reads are forwarded. Their order may differ, but
    both labels must be unique and each must carry its original value. -/
theorem forwarded (p : Plan) (r : Route) (ok : checkRoute p r = true)
    (outer : Handler) (covered : outer ∈ p.handlers) (named : outer.name = "run_diff")
    (rest : List String) (id : Nat) :
    outer.arity = 2 ∧ Calls outer.params (.strings rest, .options id) ∧
    r.driver = .driver ∧ (r.keywords.map Prod.fst).Nodup ∧
    (bindKeywords r rest id).Perm [("argv", .strings rest), ("library_options", .options id)] := by
  simp only [checkRoute, Bool.and_eq_true, decide_eq_true_eq] at ok
  obtain ⟨⟨checked, cmd, args, receiver, keys, _⟩, _⟩ := ok
  have call := dispatch p checked "diff" cmd outer covered named rest id
  rw [args] at call
  exact ⟨call.1, call.2, receiver, (keys.map Prod.fst).nodup_iff.mpr (by decide),
    keys.map (fun (kv : String × Source) => (kv.1, prepare ("diff" :: rest) id kv.2))⟩

theorem keywords_accepted (p : Plan) (r : Route) (ok : checkRoute p r = true)
    (rest : List String) (id : Nat) (key : String) (v : Value)
    (supplied : (key, v) ∈ bindKeywords r rest id) :
    key ∈ r.parameters ∧ ∃ d, (key, d) ∈ r.signature ∧ Accepts d v := by
  simp only [checkRoute, Bool.and_eq_true, decide_eq_true_eq] at ok
  obtain ⟨⟨_, _, _, _, keys, labels, sig, _⟩, _⟩ := ok
  obtain ⟨⟨k, src⟩, mem, eq⟩ := List.mem_map.mp supplied
  change (k, prepare ("diff" :: rest) id src) = (key, v) at eq
  cases eq
  have origin := keys.mem_iff.mp mem
  exact ⟨labels.mem_iff.mpr (List.mem_map.mpr ⟨_, origin, rfl⟩), src.domain,
    sig.mem_iff.mpr (List.mem_map.mpr ⟨_, origin, rfl⟩), prepared _ _ _⟩

/-- No reaching guard value may be lost, even if its replacement is
    another supported format. No list of targets may be empty. -/
theorem resolved (p : Plan) (r : Route) (ok : checkRoute p r = true)
    (format : String) (guarded : format ∈ r.formats) :
    selected r format = format ∧ candidates r format ≠ [] ∧
    ∀ e ∈ candidates r format, e.owner = .driver ∧ e.name = "run_" ++ format ∧
      e.visible = true ∧ e.arity = 1 ∧ e.input = .payload ∧ r.payload = .payload := by
  have nonempty (xs : List Endpoint) : (!xs.isEmpty) = true ↔ xs ≠ [] := by cases xs <;> simp
  simp only [checkRoute, Bool.and_eq_true, decide_eq_true_eq, List.all_eq_true, nonempty, beq_iff_eq] at ok
  obtain ⟨⟨_, _, _, driver, _, _, _, payload, _⟩, all⟩ := ok
  obtain ⟨⟨same, present⟩, valid⟩ := all format guarded
  refine ⟨same, present, ?_⟩
  intro e mem
  obtain ⟨⟨visible, arity⟩, input⟩ := valid e mem
  simp only [candidates, List.mem_filter, Bool.and_eq_true, beq_iff_eq, same, driver] at mem
  exact ⟨mem.2.1, mem.2.2, visible, arity, input.trans payload, payload⟩

end CliDiff
