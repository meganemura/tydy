import Coverage

namespace Rename

/-- Each supported method has one expression, an integer literal. -/
abbrev Bodies := List (BodyId × Int)

def Returns (methods : Frame → List String) (bodies : Bodies)
    (name : String) (chain : List Frame) (v : Int) : Prop :=
  ∃ owner, Reaches methods name chain owner ∧ bodies.lookup (owner, name) = some v

def evaluate (methods : Frame → List String) (bodies : Bodies)
    (name : String) (chain : List Frame) : Option Int := do
  let owner ← lookup methods name chain
  bodies.lookup (owner, name)

theorem evaluate_iff {methods bodies name chain v} :
    evaluate methods bodies name chain = some v ↔ Returns methods bodies name chain v := by
  unfold Returns evaluate
  simp only [← lookup_iff]
  cases lookup methods name chain <;> simp

private def sameResult (before after : Bodies) (p : Path) : Bool :=
  match evaluate Frame.before before p.sentBefore p.chain with
  | none => false
  | some v => decide (evaluate Frame.after after p.sentAfter p.chain = some v)

/-- Repeated ancestors share a body. Each declared slot must have exactly
    one literal, even if a nearer definition shadows it on a path. -/
private def complete (b : Batch) (methods : Frame → List String) (bodies : Bodies) : Bool :=
  let frames := b.paths.flatMap Path.chain
  let slots := frames.flatMap fun f => (methods f).map fun name => (f.owner, name)
  decide ((bodies.map Prod.fst).Perm slots.eraseDups)

def returnFailures (b : Batch) (before after : Bodies) : List String :=
  coverageFailures b ++
    (if complete b Frame.before before then [] else ["before_bodies"]) ++
    (if complete b Frame.after after then [] else ["after_bodies"]) ++
    (if b.paths.all (sameResult before after) then [] else ["return"])

def checkReturns (b : Batch) (before after : Bodies) : Bool :=
  (returnFailures b before after).isEmpty

/-- Both lookups succeed and select the same literal at every inventoried
    call. Two absent bodies can never stand for equal results. -/
theorem checkReturns_preserves (b : Batch) (before after : Bodies)
    (ok : checkReturns b before after = true) (e : Entry) (required : e ∈ b.inventory) :
    ∃ p ∈ b.paths, p.entry = e ∧ ∃ v,
      Returns Frame.before before b.oldName p.chain v ∧
      Returns Frame.after after b.newName p.chain v := by
  simp [checkReturns, returnFailures] at ok
  obtain ⟨coverage, _, _, results⟩ := ok
  have accepted : checkCoverage b = true := by simp [checkCoverage, coverage]
  obtain ⟨_, p, hp, key, old, new, _⟩ := checkCoverage_preserves_body b accepted e required
  have h := results p hp
  unfold sameResult at h
  rw [old, new] at h
  cases eq : evaluate Frame.before before b.oldName p.chain with
  | none => simp [eq] at h
  | some v =>
    refine ⟨p, hp, key, v, evaluate_iff.mp eq, evaluate_iff.mp ?_⟩
    simpa [eq] using h

end Rename
