import Rename

namespace Rename

/-- One literal send in the original program, paired with an entire
    receiver-first class path. Two sites can send the same message. -/
structure Entry where
  site : String
  owners : List String
  deriving DecidableEq

structure Path where
  site : String
  sentBefore : String
  sentAfter : String
  chain : List Frame

def Path.entry (p : Path) : Entry := ⟨p.site, p.chain.map Frame.owner⟩

/-- The intended rename belongs to the batch. A path cannot supply its own. -/
structure Batch where
  oldName : String
  newName : String
  family : List String
  inventory : List Entry
  rbs : List Entry
  paths : List Path

def Batch.call (b : Batch) (p : Path) : Case :=
  ⟨b.oldName, b.newName, b.family, p.sentBefore, p.sentAfter, p.chain⟩

/-- A shared ancestor must describe the same method tables on every path. -/
private def consistent (frames : List Frame) : Bool :=
  frames.all fun f => frames.all fun g =>
    f.owner != g.owner || (decide (f.before.Perm g.before) && decide (f.after.Perm g.after))

def coverageFailures (b : Batch) : List String :=
  let keys := b.inventory.map fun x => (x.site, x.owners.head?)
  let valid := !keys.isEmpty && decide keys.Nodup
  let names := b.paths.all fun p => p.sentBefore == b.oldName && p.sentAfter == b.newName
  (if valid then [] else ["inventory"]) ++
    (if b.inventory.Perm b.rbs then [] else ["rbs_coverage"]) ++
    (if b.inventory.Perm (b.paths.map Path.entry) then [] else ["path_coverage"]) ++
    (if consistent (b.paths.flatMap Path.chain) then [] else ["tables"]) ++
    (if names then [] else ["spelling"]) ++
    (if b.paths.all fun p => checkEdits (b.call p) then [] else ["edits"])

def checkCoverage (b : Batch) : Bool := (coverageFailures b).isEmpty

/-- For each original entry the evidence contains a path with that site
    and those actual frame owners, validated under the same rename. -/
theorem checkCoverage_preserves_body (b : Batch) (ok : checkCoverage b = true)
    (e : Entry) (required : e ∈ b.inventory) :
    e ∈ b.rbs ∧ ∃ p ∈ b.paths, p.entry = e ∧ p.sentBefore = b.oldName ∧
      p.sentAfter = b.newName ∧ checkEdits (b.call p) = true ∧
      ∃ owner, Reaches Frame.before b.oldName p.chain owner ∧
        Reaches Frame.after b.newName p.chain owner ∧
        ∀ id, Origin (b.call p) owner id ↔ id = (owner, b.oldName) := by
  simp [checkCoverage, coverageFailures] at ok
  obtain ⟨_, rbs, paths, _, names, checked⟩ := ok
  obtain ⟨p, hp, eq⟩ := List.mem_map.mp (paths.mem_iff.mp required)
  obtain ⟨before, after⟩ := names p hp
  have pass := checked p hp
  refine ⟨rbs.mem_iff.mp required, p, hp, eq, before, after, pass, ?_⟩
  obtain ⟨owner, old, new, origin⟩ := checkEdits_preserves_body (b.call p) pass
  exact ⟨owner, before ▸ old, after ▸ new, by simpa only [Batch.call, before] using origin⟩

end Rename
