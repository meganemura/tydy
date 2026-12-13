/-!
RBS::CLI selects a handler by prefixing the chosen command. This model
checks the two required positional arguments at the point of the send.
Array contents are observed only here. No handler body is executed.
-/
namespace CliDispatch

inductive Domain where
  | string | strings | options | top
  deriving DecidableEq

inductive Value where
  | string (text : String)
  | strings (items : List String)
  | options (id : Nat)
  | other

def Accepts : Domain → Value → Prop
  | .top, _ | .string, .string _ | .strings, .strings _ | .options, .options _ => True
  | _, _ => False

def sample : Domain → Value
  | .string => .string ""
  | .strings => .strings []
  | .options => .options 0
  | .top => .other

theorem sample_ok (d : Domain) : Accepts d (sample d) := by cases d <;> trivial

def fits (actual formal : Domain) : Bool := decide (actual = formal ∨ formal = .top)

theorem fits_iff (actual formal : Domain) :
    fits actual formal = true ↔ ∀ v, Accepts actual v → Accepts formal v := by
  constructor
  · intro h v hv
    simp [fits] at h
    rcases h with rfl | rfl
    · exact hv
    · trivial
  · intro h
    have witness := h _ (sample_ok actual)
    cases actual <;> cases formal <;> simp_all [Accepts, sample, fits]

abbrev Contract := Domain × Domain
abbrev Args := Value × Value

def Calls (d : Contract) (args : Args) := Accepts d.1 args.1 ∧ Accepts d.2 args.2

def compatible (actual formal : Contract) :=
  fits actual.1 formal.1 && fits actual.2 formal.2

/-- Each argument can vary independently. The other position is inhabited. -/
theorem compatible_iff (actual formal : Contract) :
    compatible actual formal = true ↔ ∀ args, Calls actual args → Calls formal args := by
  simp only [compatible, Bool.and_eq_true, fits_iff]
  constructor
  · rintro ⟨left, right⟩ args h
    exact ⟨left _ h.1, right _ h.2⟩
  · intro h
    exact ⟨fun v hv => (h (v, sample actual.2) ⟨hv, sample_ok _⟩).1,
           fun v hv => (h (sample actual.1, v) ⟨sample_ok _, hv⟩).2⟩

/-- The post-parse argv contains the command followed by its arguments.
    The identifier represents a particular LibraryOptions instance. -/
inductive Source where
  | remaining | options | literal (text : String)
  deriving DecidableEq

def Source.domain : Source → Domain
  | .remaining => .strings
  | .options => .options
  | .literal _ => .string

def prepare (argv : List String) (id : Nat) : Source → Value
  | .remaining => .strings argv.tail
  | .options => .options id
  | .literal s => .string s

theorem prepared (argv : List String) (id : Nat) (src : Source) :
    Accepts src.domain (prepare argv id src) := by cases src <;> trivial

structure Handler where
  name : String
  arity : Nat
  params : Contract
  deriving DecidableEq

structure Plan where
  commands : List String
  handlers : List Handler
  args : Source × Source

def Plan.actual (p : Plan) : Contract := (p.args.1.domain, p.args.2.domain)

def targets (p : Plan) (cmd : String) := p.handlers.filter fun h => h.name == "run_" ++ cmd

def shape (p : Plan) := p.commands.all fun cmd =>
  !(targets p cmd).isEmpty && (targets p cmd).all fun h => h.arity == 2

def check (p : Plan) := shape p && p.commands.all fun cmd =>
  (targets p cmd).all fun h => compatible p.actual h.params

def Spec (p : Plan) : Prop :=
  ∀ cmd ∈ p.commands, (targets p cmd ≠ []) ∧
    ∀ h ∈ targets p cmd, h.arity = 2 ∧ ∀ args, Calls p.actual args → Calls h.params args

/-- Missing targets cannot pass vacuously. Check every matching candidate. -/
theorem check_iff (p : Plan) : check p = true ↔ Spec p := by
  have nonempty (xs : List Handler) : (!xs.isEmpty) = true ↔ xs ≠ [] := by cases xs <;> simp
  simp only [check, shape, Bool.and_eq_true, List.all_eq_true, nonempty, beq_iff_eq, compatible_iff]
  constructor
  · rintro ⟨existsAndArity, contracts⟩ cmd mem
    exact ⟨(existsAndArity cmd mem).1, fun h hm =>
      ⟨(existsAndArity cmd mem).2 h hm, contracts cmd mem h hm⟩⟩
  · intro spec
    exact ⟨fun cmd mem => ⟨(spec cmd mem).1, fun h hm => ((spec cmd mem).2 h hm).1⟩,
           fun cmd mem h hm => ((spec cmd mem).2 h hm).2⟩

/-- Runtime resolution must be among the supplied candidates. -/
theorem dispatch (p : Plan) (ok : check p = true) (cmd : String) (mem : cmd ∈ p.commands)
    (h : Handler) (covered : h ∈ p.handlers) (resolved : h.name = "run_" ++ cmd)
    (rest : List String) (id : Nat) :
    h.arity = 2 ∧ Calls h.params (prepare (cmd :: rest) id p.args.1, prepare (cmd :: rest) id p.args.2) := by
  have hit : h ∈ targets p cmd := List.mem_filter.mpr ⟨covered, by simp [resolved]⟩
  obtain ⟨arity, safe⟩ := ((check_iff p).mp ok cmd mem).2 h hit
  exact ⟨arity, safe _ ⟨prepared _ _ _, prepared _ _ _⟩⟩

end CliDispatch
