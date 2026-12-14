/-!
Inlining a single temporary at the first receiver evaluated in a call tree.
Arguments can perform calls of their own. All local reads are explicit.
-/
namespace Receiver

inductive Atom where
  | const (name : String)
  | sym (name : String)
  | str (text : String)
  | int (n : Int)
  deriving DecidableEq

mutual
  inductive Expr where
    | read (name : String)
    | atom (a : Atom)
    | call (receiver : Expr) (name : String) (args : Args)
    deriving DecidableEq

  inductive Args where
    | nil
    | cons (head : Expr) (tail : Args)
    deriving DecidableEq
end

abbrev Result (S E A : Type) := Except E A × S

structure Model (V S E : Type) where
  atom : Atom → S → Result S E V
  send : V → String → List V → S → Result S E V

variable {V S E A B : Type}

def step (out : Result S E A) (k : A → S → Result S E B) : Result S E B :=
  match out with
  | (.ok value, state) => k value state
  | (.error e, state) => (.error e, state)

mutual
  def eval (m : Model V S E) (env : String → V) (s : S) : Expr → Result S E V
    | .read x => (.ok (env x), s)
    | .atom a => m.atom a s
    | .call r name args =>
      step (eval m env s r) fun v state =>
        step (arguments m env state args) fun vs next => m.send v name vs next

  def arguments (m : Model V S E) (env : String → V) (s : S) : Args → Result S E (List V)
    | .nil => (.ok [], s)
    | .cons x xs =>
      step (eval m env s x) fun v state =>
        step (arguments m env state xs) fun vs next => (.ok (v :: vs), next)
end

theorem receiver_error (m : Model V S E) (env : String → V) (s : S) (r name args e state)
    (failed : eval m env s r = (.error e, state)) :
    eval m env s (.call r name args) = (.error e, state) := by
  simp [eval, step, failed]

theorem argument_error (m : Model V S E) (env : String → V) (s : S) (r name x xs v state e finalState)
    (receiver : eval m env s r = (.ok v, state)) (failed : eval m env state x = (.error e, finalState)) :
    eval m env s (.call r name (.cons x xs)) = (.error e, finalState) := by
  simp [eval, step, receiver, arguments, failed]

/-- An earlier argument may already have changed the state before a later one fails. -/
theorem later_error (m : Model V S E) (env : String → V) (s : S) (x xs v state e finalState)
    (first : eval m env s x = (.ok v, state)) (failed : arguments m env state xs = (.error e, finalState)) :
    arguments m env s (.cons x xs) = (.error e, finalState) := by
  simp [arguments, step, first, failed]

theorem send_skipped (m : Model V S E) (env : String → V) (s : S) (r name xs v state e finalState)
    (receiver : eval m env s r = (.ok v, state)) (failed : arguments m env state xs = (.error e, finalState)) :
    eval m env s (.call r name xs) = (.error e, finalState) := by
  simp [eval, step, receiver, failed]

mutual
  def inScope (params : List String) : Expr → Bool
    | .read x => decide (x ∈ params)
    | .atom _ => true
    | .call r _ args => inScope params r && scopedArgs params args

  def scopedArgs (params : List String) : Args → Bool
    | .nil => true
    | .cons x xs => inScope params x && scopedArgs params xs
end

def bind (env : String → V) (tmp : String) (value : V) (name : String) : V :=
  if name = tmp then value else env name

variable (m : Model V S E) (env : String → V) (params : List String) (tmp : String)

-- The unchanged arguments must not depend on the eliminated binding.
mutual
  private theorem same (fresh : tmp ∉ params) (v : V) (s : S) (x : Expr)
      (ok : inScope params x = true) :
      eval m (bind env tmp v) s x = eval m env s x := by
    cases x with
    | atom => rfl
    | read name =>
      simp [inScope] at ok
      have ne : name ≠ tmp := by intro eq; exact fresh (eq ▸ ok)
      simp [eval, bind, ne]
    | call r name args =>
      simp only [inScope, Bool.and_eq_true] at ok
      simp only [eval, same fresh v s r ok.1, sameArgs fresh v _ args ok.2]

  private theorem sameArgs (fresh : tmp ∉ params) (v : V) (s : S) (args : Args)
      (ok : scopedArgs params args = true) :
      arguments m (bind env tmp v) s args = arguments m env s args := by
    cases args with
    | nil => rfl
    | cons x xs =>
      simp only [scopedArgs, Bool.and_eq_true] at ok
      simp only [arguments, same fresh v s x ok.1, sameArgs fresh v _ xs ok.2]
end

def firstUse (rhs : Expr) : Expr → Expr → Bool
  | .read x, after => decide (x = tmp ∧ after = rhs)
  | .call r name args, .call r' name' args' =>
    decide (name = name' ∧ args = args') && scopedArgs params args && firstUse rhs r r'
  | _, _ => false

def check (rhs body after : Expr) : Bool :=
  decide (tmp ∉ params) && inScope params rhs && firstUse params tmp rhs body after

def run (tmp : String) (rhs body : Expr) (s : S) : Result S E V :=
  step (eval m env s rhs) fun v state => eval m (bind env tmp v) state body

theorem validated (rhs body after : Expr) (s : S) (ok : check params tmp rhs body after = true) :
    run m env tmp rhs body s = eval m env s after := by
  simp only [check, Bool.and_eq_true, decide_eq_true_eq] at ok
  obtain ⟨⟨fresh, valid⟩, h⟩ := ok
  cases body with
  | atom => cases after <;> contradiction
  | read name =>
    simp [firstUse] at h
    obtain ⟨rfl, rfl⟩ := h
    unfold run
    cases eval m env s after with
    | mk result state => cases result <;> simp [step, eval, bind]
  | call r name args =>
    cases after with
    | read | atom => contradiction
    | call r' name' args' =>
      simp only [firstUse, Bool.and_eq_true, decide_eq_true_eq] at h
      obtain ⟨⟨⟨rfl, rfl⟩, independent⟩, recurse⟩ := h
      have hr := validated rhs r r' s (by simp [check, fresh, recurse, valid])
      rw [eval, ← hr]
      unfold run
      cases eval m env s rhs with
      | mk result state =>
        cases result with
        | error => rfl
        | ok v => simp only [step, eval, sameArgs m env params tmp fresh v _ args independent]

-- Even a second read that appears unchanged in a later argument is unsafe.
example : check ["x"] "t" (.read "x")
    (.call (.read "t") "f" (.cons (.read "t") .nil))
    (.call (.read "x") "f" (.cons (.read "t") .nil)) = false := by decide

-- Reject undeclared inputs and temporary names that shadow parameters.
example : check ["x"] "t" (.read "z") (.read "t") (.read "z") = false := by decide
example : check ["x"] "x" (.read "x") (.read "x") (.read "x") = false := by decide

/-! A copied name can be a zero-argument send to self or a local read. -/
namespace NameUse

inductive Use where
  | send (name : String)
  | localRead (name : String)

def expr : Use → Expr
  | .send name => .call (.read "self") name .nil
  | .localRead name => .read name

def preserves (name : String) (after : Use) : Prop :=
  ∀ (W T F : Type) (model : Model W T F) (locals : String → W) (state : T),
    eval model locals state (expr (.send name)) = eval model locals state (expr after)

-- Even when the call and every local return the same value, observing
-- just the messages distinguishes a skipped or differently named send.
private def trace : Model Unit (List String) Unit where
  atom := fun _ s => (.ok (), s)
  send := fun _ name _ s => (.ok (), name :: s)

theorem preserves_iff (name : String) (after : Use) :
    preserves name after ↔ after = .send name := by
  constructor
  · intro h
    have observed := h _ _ _ trace (fun _ => ()) []
    cases after <;> simp [expr, eval, arguments, step, trace] at observed ⊢
    exact observed.symm
  · rintro rfl
    intro _ _ _ _ _ _
    rfl

theorem skipped_error (model : Model V S E) (locals : String → V) (state : S)
    (name : String) (e : E) (finalState : S)
    (failed : model.send (locals "self") name [] state = (.error e, finalState)) :
    eval model locals state (expr (.send name)) ≠ eval model locals state (expr (.localRead name)) := by
  simp [expr, eval, arguments, step, failed]

end NameUse

namespace Defined

/-- Direct operands only. A qualified call could evaluate its receiver. -/
inductive Operand where
  | variableRead (name : String)
  | literal (value : String)
  | bareCall (name : String)

def expression : Operand → Expr
  | .variableRead name => .read name
  | .literal value => .atom (.str value)
  | .bareCall name => .call (.read "self") name .nil

/-- A probe reports both availability and the syntactic kind when present. -/
def observed (kind : String) (present : Bool) : Option String :=
  if present then some kind else none

theorem observed_eq_iff (oldKind newKind : String) (before after : Bool) :
    observed oldKind before = observed newKind after ↔
      before = after ∧ (before = true → oldKind = newKind) := by
  cases before <;> cases after <;> simp [observed]

/-- Booleans and nil each have their own label. Strings, numbers and
    symbols in the constant commands all report "expression". -/
inductive LiteralKind where
  | expression | nilValue | trueValue | falseValue

def literalTag : LiteralKind → String
  | .expression => "expression"
  | .nilValue => "nil"
  | .trueValue => "true"
  | .falseValue => "false"

theorem constant_ne (lit : LiteralKind) (available : Bool) :
    observed "constant" available ≠ observed (literalTag lit) true := by
  rw [Ne, observed_eq_iff]
  cases lit <;> simp [literalTag]

def classify (present : String → Bool) : Operand → Option String
  | .variableRead _ => some "local-variable"
  | .literal _ => observed (literalTag .expression) true
  | .bareCall name => observed "method" (present name)

/-- Assignment or parameter passing evaluates the value before the probe. -/
def saved (model : Model V S E) (locals : String → V) (state : S) (op : Operand) :
    Result S E (Option String) :=
  step (eval model locals state (expression op)) fun _ s => (.ok (some "local-variable"), s)

/-- Substitution can remove that evaluation entirely. -/
def expanded (present : String → Bool) (state : S) (op : Operand) : Result S E (Option String) :=
  (.ok (classify present op), state)

theorem saved_iff (model : Model V S E) (locals : String → V) (state : S)
    (present : String → Bool) (op : Operand) :
    saved model locals state op = expanded present state op ↔
      ∃ name, op = .variableRead name := by
  cases op with
  | variableRead => simp [saved, expression, eval, step, expanded, classify]
  | literal value =>
    cases ha : model.atom (.str value) state with
    | mk outcome s =>
      cases outcome <;> simp [saved, expression, eval, step, expanded, classify, observed, literalTag, ha]
  | bareCall name =>
    cases hs : model.send (locals "self") name [] state with
    | mk outcome s =>
      cases outcome <;> cases h : present name <;>
        simp [saved, expression, eval, arguments, step, expanded, classify, observed, hs, h]

/-- Extracting the method operand forces the send, including all its
    effects and any exception. The direct probe never sends. -/
theorem forced_call (model : Model V S E) (locals : String → V) (state : S)
    (name : String) (outcome : Except E V) (finalState : S)
    (sent : model.send (locals "self") name [] state = (outcome, finalState)) :
    saved model locals state (.bareCall name) =
      (outcome.map (fun _ => some "local-variable"), finalState) := by
  cases outcome <;> simp [saved, step, expression, eval, arguments, sent, Except.map]

/-- Extracting a whole probe or call before its immediate return only
    stores its result. Assume a fresh name and no observer of locals. -/
theorem immediate_return (model : Model V S E) (locals : String → V) (name : String)
    (result : Result S E V) :
    (step result fun v s => eval model (bind locals name v) s (.read name)) = result := by
  obtain ⟨outcome, s⟩ := result
  cases outcome <;> simp [step, eval, bind]

/-- A missing variable and a variable set to nil have the same value.
    The outer option records whether the variable has been set. -/
abbrev Slot (V : Type) := Option (Option V)

inductive ReaderProbe where
  | field
  | send (name : String)
  | localRead
  deriving DecidableEq

def inspect (slot : Slot V) (methods : String → Bool) : ReaderProbe → Option String
  | .field => observed "instance-variable" slot.isSome
  | .send name => observed "method" (methods name)
  | .localRead => some "local-variable"

theorem assigned_nil (methods : String → Bool) :
    (none : Slot V).join = (some (none : Option V)).join ∧
      inspect (none : Slot V) methods .field ≠ inspect (some (none : Option V)) methods .field := by
  simp [inspect, observed]

def replaceField (reader : String) : ReaderProbe → ReaderProbe
  | .field => .send reader
  | other => other

/-- Only a probe of the field is rewritten, but adding the reader can
    affect the availability seen by another, unchanged probe. -/
theorem reader_iff (slot : Slot V) (methods : String → Bool) (reader : String)
    (fresh : methods reader = false) (probe : ReaderProbe) :
    inspect slot methods probe = inspect slot (bind methods reader true) (replaceField reader probe) ↔
      probe ≠ .field ∧ probe ≠ .send reader := by
  cases probe with
  | field => cases slot <;> simp [inspect, replaceField, bind, observed_eq_iff]
  | send name =>
    by_cases same : name = reader
    · simp [same, inspect, replaceField, bind, fresh, observed]
    · simp [same, inspect, replaceField, bind]
  | localRead => simp [inspect, replaceField]

/-- Method extraction introduces a helper without rewriting the observed
    variable at a different site. -/
theorem introduced_iff (slot : Slot V) (methods : String → Bool) (name : String)
    (fresh : methods name = false) (probe : ReaderProbe) :
    inspect slot methods probe = inspect slot (bind methods name true) probe ↔
      probe ≠ .send name := by
  cases probe with
  | field | localRead => simp [inspect]
  | send other =>
    by_cases same : other = name
    · simp [same, inspect, bind, fresh, observed]
    · simp [same, inspect, bind]

/-- Compare the answers in order. Both commands add a private method.
    Only encapsulation also rewrites field probes. -/
theorem probes_iff (slot : Slot V) (methods : String → Bool) (name : String)
    (fresh : methods name = false) (rewriteField : Bool) (probes : List ReaderProbe) :
    probes.map (inspect slot methods) =
      (probes.map (if rewriteField then replaceField name else id)).map
        (inspect slot (bind methods name true)) ↔
      .send name ∉ probes ∧ (rewriteField = true → .field ∉ probes) := by
  induction probes with
  | nil => simp
  | cons head tail ih =>
    simp only [List.map_cons, List.cons.injEq, ih]
    cases rewriteField <;>
      simp [introduced_iff slot methods name fresh, reader_iff slot methods name fresh,
        not_or, eq_comm, and_assoc, and_left_comm, and_comm]

end Defined

namespace Reflection

inductive Visibility where
  | absent | publicMethod | protectedMethod | privateMethod
  deriving DecidableEq

abbrev Methods := String → Visibility

def lookup (own inherited : Methods) (name : String) (ancestors : Bool) : Visibility :=
  if own name = .absent ∧ ancestors then inherited name else own name

inductive Flag where
  | off | on | input

def enabled (runtime : Bool) : Flag → Bool
  | .off => false
  | .on => true
  | .input => runtime

inductive Query where
  | responds (includeAll : Flag)
  | privateDefined (ancestors : Flag)

def answer (own inherited : Methods) (name : String) (runtime : Bool) : Query → Bool
  | .responds flag =>
    match lookup own inherited name true with
    | .absent => false
    | .publicMethod => true
    | .protectedMethod | .privateMethod => enabled runtime flag
  | .privateDefined flag =>
    decide (lookup own inherited name (enabled runtime flag) = .privateMethod)

/-- Unknown flags can have either truth value. In private_method_defined?
    the flag only affects inherited methods. -/
def maySeePrivate : Query → Bool
  | .responds .off => false
  | _ => true

theorem preserved_iff (own inherited : Methods) (name target : String) (q : Query)
    (fresh : own name = .absent) (unclaimed : inherited name = .absent) :
    (∀ runtime, answer own inherited target runtime q =
      answer (bind own name .privateMethod) inherited target runtime q) ↔
      (target ≠ name ∨ maySeePrivate q = false) := by
  by_cases same : target = name
  · subst target
    cases q with
    | responds flag | privateDefined flag =>
      cases flag <;> simp [answer, lookup, enabled, maySeePrivate, bind, fresh, unclaimed, Bool.forall_bool]
  · cases q <;> simp [answer, lookup, bind, same] <;> split <;> simp_all <;> rfl

/-- Successful dispatch can enter a body, return a Method or return
    an UnboundMethod. The body itself is outside this lookup model. -/
inductive Access where
  | invoke | bound | unbound
  deriving DecidableEq

inductive FailureClass where
  | noMethodError | nameError
  deriving DecidableEq

inductive Reason where
  | missing | privateMethod | protectedMethod
  deriving DecidableEq

inductive Outcome where
  | success (access : Access)
  | failure (kind : FailureClass) (reason : Reason)
  deriving DecidableEq

def dispatch (op : Access) (publicOnly : Bool) (visibility : Visibility) : Outcome :=
  let fail := Outcome.failure (if op = .invoke then .noMethodError else .nameError)
  match visibility with
  | .absent => fail .missing
  | .publicMethod => .success op
  | .privateMethod => if publicOnly then fail .privateMethod else .success op
  | .protectedMethod => if publicOnly then fail .protectedMethod else .success op

def exceptionClass : Outcome → Option FailureClass
  | .success _ => none
  | .failure kind _ => some kind

/-- Public-only lookup still fails, but the reported reason changes.
    Checking only the exception class loses precisely this distinction. -/
theorem dispatch_iff (own inherited : Methods) (name target : String) (op : Access) (publicOnly : Bool)
    (fresh : own name = .absent) (unclaimed : inherited name = .absent) :
    let before := dispatch op publicOnly (lookup own inherited target true)
    let after := dispatch op publicOnly (lookup (bind own name .privateMethod) inherited target true)
    (before = after ↔ target ≠ name) ∧
    (exceptionClass before = exceptionClass after ↔ target ≠ name ∨ publicOnly = true) := by
  by_cases same : target = name
  · subst target
    cases publicOnly <;> simp [lookup, fresh, unclaimed, bind, dispatch, exceptionClass]
  · simp [lookup, bind, same]

end Reflection
end Receiver
