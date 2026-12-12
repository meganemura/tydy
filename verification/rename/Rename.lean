namespace Rename

/-- One class on a fixed receiver-to-root path, with its own methods on each side. -/
structure Frame where
  owner : String
  before : List String
  after : List String

/-- One call site and one possible receiver class. The family is supplied by the test. -/
structure Case where
  oldName : String
  newName : String
  family : List String
  sentBefore : String
  sentAfter : String
  chain : List Frame

/-- Ruby's first definition wins. The tail rule requires the nearer class to be silent. -/
inductive Reaches (methods : Frame → List String) (name : String) : List Frame → String → Prop
  | here {f fs} : name ∈ methods f → Reaches methods name (f :: fs) f.owner
  | inherited {f fs owner} : name ∉ methods f → Reaches methods name fs owner →
      Reaches methods name (f :: fs) owner

def expected (c : Case) (owner : String) : String :=
  if c.sentBefore = c.oldName ∧ owner ∈ c.family then c.newName else c.sentBefore

/-- Both calls resolve to the same class and the new spelling follows the target family. -/
def Spec (c : Case) : Prop :=
  ∃ owner, Reaches Frame.before c.sentBefore c.chain owner ∧
    c.sentAfter = expected c owner ∧ Reaches Frame.after c.sentAfter c.chain owner

def lookup (methods : Frame → List String) (name : String) : List Frame → Option String
  | [] => none
  | f :: fs => if name ∈ methods f then some f.owner else lookup methods name fs

theorem lookup_iff {methods : Frame → List String} {name owner : String} {chain : List Frame} :
    lookup methods name chain = some owner ↔ Reaches methods name chain owner := by
  induction chain with
  | nil =>
    constructor
    · simp [lookup]
    · intro h; cases h
  | cons f fs ih =>
    by_cases hit : name ∈ methods f
    · simp only [lookup, if_pos hit, Option.some.injEq]
      constructor
      · rintro rfl
        exact .here hit
      · intro h
        cases h with
        | here => rfl
        | inherited miss => contradiction
    · simp only [lookup, if_neg hit, ih]
      constructor
      · exact .inherited hit
      · intro h
        cases h with
        | here => contradiction
        | inherited _ h => exact h

def failed (c : Case) : List String :=
  match lookup Frame.before c.sentBefore c.chain with
  | none => ["before_missing"]
  | some owner =>
    (if c.sentAfter = expected c owner then [] else ["name"]) ++
    (if lookup Frame.after c.sentAfter c.chain = some owner then [] else ["owner"])

def checkSpec (c : Case) : Bool := (failed c).isEmpty

theorem checkSpec_iff (c : Case) : checkSpec c = true ↔ Spec c := by
  unfold Spec
  simp only [← lookup_iff]
  unfold checkSpec failed
  cases lookup Frame.before c.sentBefore c.chain with
  | none => simp
  | some owner =>
    by_cases name : c.sentAfter = expected c owner <;>
      by_cases same : lookup Frame.after c.sentAfter c.chain = some owner <;>
      simp [name, same]

/-- With a fresh destination, an exact family rename preserves dispatch for a
    targeted call, even through an arbitrary number of inheriting classes. -/
theorem exact_rename {chain : List Frame} {oldName newName owner : String} {family : List String}
    (hit : Reaches Frame.before oldName chain owner) (target : owner ∈ family)
    (fresh : ∀ f ∈ chain, newName ∉ f.before)
    (edits : ∀ f ∈ chain, f.after = f.before.map fun n =>
      if n = oldName ∧ f.owner ∈ family then newName else n) :
    Reaches Frame.after newName chain owner := by
  induction hit with
  | @here f fs present =>
    apply Reaches.here
    rw [edits f (by simp)]
    exact List.mem_map.mpr ⟨oldName, present, if_pos ⟨rfl, target⟩⟩
  | @inherited f fs owner miss _ ih =>
    apply Reaches.inherited
    · rw [edits f (by simp)]
      intro h
      obtain ⟨n, hn, eq⟩ := List.mem_map.mp h
      split at eq
      · rename_i rename
        exact miss (rename.1 ▸ hn)
      · exact fresh f (by simp) (eq ▸ hn)
    · exact ih target (fun g hg => fresh g (by simp [hg])) (fun g hg => edits g (by simp [hg]))

end Rename
