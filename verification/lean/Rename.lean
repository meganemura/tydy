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

def renamed (oldName newName : String) (family : List String) (owner name : String) : String :=
  if name = oldName ∧ owner ∈ family then newName else name

def expected (c : Case) (owner : String) : String :=
  renamed c.oldName c.newName c.family owner c.sentBefore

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
    (edits : ∀ f ∈ chain, f.after.Perm (f.before.map (renamed oldName newName family f.owner))) :
    Reaches Frame.after newName chain owner := by
  induction hit with
  | @here f fs present =>
    apply Reaches.here
    rw [(edits f (by simp)).mem_iff]
    exact List.mem_map.mpr ⟨oldName, present, if_pos ⟨rfl, target⟩⟩
  | @inherited f fs owner miss _ ih =>
    apply Reaches.inherited
    · rw [(edits f (by simp)).mem_iff]
      intro h
      obtain ⟨n, hn, eq⟩ := List.mem_map.mp h
      unfold renamed at eq
      split at eq
      · rename_i rename
        exact miss (rename.1 ▸ hn)
      · exact fresh f (by simp) (eq ▸ hn)
    · exact ih target (fun g hg => fresh g (by simp [hg])) (fun g hg => edits g (by simp [hg]))

/-- An unchanged send may share the old spelling with an unrelated method.
    No intervening class can acquire this name because all edits introduce
    only the fresh destination. -/
private theorem untouched {chain : List Frame} {oldName newName owner name : String}
    {family : List String} (hit : Reaches Frame.before name chain owner)
    (other : ¬(name = oldName ∧ owner ∈ family)) (distinct : name ≠ newName)
    (edits : ∀ f ∈ chain, f.after.Perm (f.before.map (renamed oldName newName family f.owner))) :
    Reaches Frame.after name chain owner := by
  induction hit with
  | @here f fs present =>
    apply Reaches.here
    rw [(edits f (by simp)).mem_iff]
    exact List.mem_map.mpr ⟨name, present, if_neg other⟩
  | @inherited f fs owner miss _ ih =>
    apply Reaches.inherited
    · rw [(edits f (by simp)).mem_iff]
      intro h
      obtain ⟨n, hn, eq⟩ := List.mem_map.mp h
      unfold renamed at eq
      split at eq
      · exact distinct eq.symm
      · exact miss (eq ▸ hn)
    · exact ih other (fun g hg => edits g (by simp [hg]))

/-- A body is identified by its original owner and method name. -/
abbrev BodyId := String × String

def Declared (chain : List Frame) (id : BodyId) : Prop :=
  ∃ f ∈ chain, f.owner = id.1 ∧ id.2 ∈ f.before

private theorem declared {chain : List Frame} {owner name : String}
    (hit : Reaches Frame.before name chain owner) : Declared chain (owner, name) := by
  induction hit with
  | @here f fs present => exact ⟨f, by simp, rfl, present⟩
  | inherited _ _ ih =>
    obtain ⟨f, hf, same, present⟩ := ih
    exact ⟨f, List.mem_cons_of_mem _ hf, same, present⟩

/-- Could this original definition have supplied the post-edit slot? -/
def Origin (c : Case) (owner : String) (id : BodyId) : Prop :=
  Declared c.chain id ∧ id.1 = owner ∧
    renamed c.oldName c.newName c.family id.1 id.2 = c.sentAfter

/-- For every previously resolved send, the new dispatch reaches the same
    owner, and its slot has exactly one original body ID. -/
theorem preserves_body (c : Case) (owner : String)
    (hit : Reaches Frame.before c.sentBefore c.chain owner)
    (send : c.sentAfter = expected c owner)
    (fresh : ∀ f ∈ c.chain, c.newName ∉ f.before)
    (edits : ∀ f ∈ c.chain, f.after.Perm (f.before.map (renamed c.oldName c.newName c.family f.owner))) :
    Reaches Frame.after c.sentAfter c.chain owner ∧
      ∀ id, Origin c owner id ↔ id = (owner, c.sentBefore) := by
  have distinct {id : BodyId} (d : Declared c.chain id) : id.2 ≠ c.newName := by
    obtain ⟨f, hf, _, present⟩ := d
    intro eq
    exact fresh f hf (eq ▸ present)
  have original : c.sentBefore ≠ c.newName := distinct (declared hit)
  constructor
  · rw [send]
    by_cases target : c.sentBefore = c.oldName ∧ owner ∈ c.family
    · simp only [expected, renamed, if_pos target]
      rw [target.1] at hit
      exact exact_rename hit target.2 fresh edits
    · simp only [expected, renamed, if_neg target]
      exact untouched hit target original edits
  · rintro ⟨o, n⟩
    constructor
    · rintro ⟨d, rfl, eq⟩
      have alt : n ≠ c.newName := distinct d
      rw [send] at eq
      simp only [expected, renamed] at eq
      split at eq <;> split at eq <;> simp_all
    · intro eq
      rw [eq]
      exact ⟨declared hit, rfl, send.symm⟩

/-- Check the hypotheses on the entire supplied path. Ruby can enumerate
    method names in different orders before and after a valid rename. -/
def editFailures (c : Case) : List String :=
  let fresh := c.chain.all fun f => decide (c.newName ∉ f.before)
  let exactTables := c.chain.all fun f =>
    decide (f.after.Perm (f.before.map (renamed c.oldName c.newName c.family f.owner)))
  failed c ++ (if fresh then [] else ["fresh"]) ++
    (if exactTables then [] else ["table_edits"])

def checkEdits (c : Case) : Bool := (editFailures c).isEmpty

theorem checkEdits_iff (c : Case) :
    checkEdits c = true ↔ Spec c ∧
      (∀ f ∈ c.chain, c.newName ∉ f.before) ∧
      (∀ f ∈ c.chain, f.after.Perm (f.before.map (renamed c.oldName c.newName c.family f.owner))) := by
  rw [← checkSpec_iff]
  simp [checkEdits, editFailures, checkSpec]

/-- Successful edit validation supplies all hypotheses of preserves_body. -/
theorem checkEdits_preserves_body (c : Case) (ok : checkEdits c = true) :
    ∃ owner, Reaches Frame.before c.sentBefore c.chain owner ∧
      Reaches Frame.after c.sentAfter c.chain owner ∧
      ∀ id, Origin c owner id ↔ id = (owner, c.sentBefore) := by
  obtain ⟨⟨owner, hit, send, _⟩, fresh, edits⟩ := (checkEdits_iff c).mp ok
  exact ⟨owner, hit, preserves_body c owner hit send fresh edits⟩

/-- A plain defined? probe observes availability without executing the method. -/
def available (methods : Frame → List String) (name : String) (chain : List Frame) : Bool :=
  (lookup methods name chain).isSome

/-- The guard must account for the fresh destination as well as the old
    spelling. A negative probe can be just as observable as a positive one. -/
def probesClear (oldName newName : String) (probes : List String) : Bool :=
  probes.all fun name => decide (name ≠ oldName ∧ name ≠ newName)

theorem probes_preserved {oldName newName : String} {family probes : List String}
    {chain : List Frame} (ok : probesClear oldName newName probes = true)
    (edits : ∀ f ∈ chain, f.after.Perm (f.before.map (renamed oldName newName family f.owner)))
    (name : String) (observed : name ∈ probes) :
    available Frame.before name chain = available Frame.after name chain := by
  simp only [probesClear, List.all_eq_true, decide_eq_true_eq] at ok
  obtain ⟨old, fresh⟩ := ok name observed
  unfold available
  induction chain with
  | nil => rfl
  | cons f fs ih =>
    have mem : name ∈ f.after ↔ name ∈ f.before := by
      rw [(edits f (by simp)).mem_iff]
      constructor
      · intro h
        obtain ⟨n, present, eq⟩ := List.mem_map.mp h
        unfold renamed at eq
        split at eq
        · exact absurd eq.symm fresh
        · exact eq ▸ present
      · exact fun h => List.mem_map.mpr ⟨name, h, by simp [renamed, old]⟩
    by_cases hit : name ∈ f.before
    · simp [lookup, hit, mem]
    · simpa only [lookup, mem, if_neg hit] using ih (fun g hg => edits g (by simp [hg]))

theorem checkEdits_preserves_probes (c : Case) (ok : checkEdits c = true)
    (probes : List String) (clear : probesClear c.oldName c.newName probes = true)
    (name : String) (observed : name ∈ probes) :
    available Frame.before name c.chain = available Frame.after name c.chain :=
  probes_preserved clear ((checkEdits_iff c).mp ok).2.2 name observed

end Rename
