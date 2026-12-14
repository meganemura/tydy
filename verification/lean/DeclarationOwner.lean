/-!
A source name is relative to its lexical owner. Use an empty owner
for absolute names. References on the right of an alias are already
resolved by RBS and can have a different owner.
-/
namespace DeclarationOwner

abbrev Path := List String

structure Alias where
  owner : Path
  written : Path
  target : Path
deriving DecidableEq

def path (a : Alias) := a.owner ++ a.written

def rename (old : Path) (fresh : String) (p : Path) : Path :=
  if old.isPrefixOf p then p.set (old.length - 1) fresh else p

def edit (old : Path) (fresh : String) (a : Alias) : Alias :=
  let b := { a with target := rename old fresh a.target }
  let i := old.length - 1
  if old.isPrefixOf (path a) then
    if i < a.owner.length then
      { b with owner := a.owner.set i fresh }
    else
      { b with written := a.written.set (i - a.owner.length) fresh }
  else b

/-- A component in the enclosing scope is changed there. An edit in
    the written suffix accounts for all implicit components. -/
theorem resolved (old : Path) (fresh : String) (a : Alias) :
    path (edit old fresh a) = rename old fresh (path a) ∧
    (edit old fresh a).target = rename old fresh a.target := by
  unfold edit
  split
  · dsimp only
    split <;> simp_all [path, rename]
  · simp_all [path, rename]

theorem rename_at (base suffix : Path) (old fresh : String) :
    rename (base ++ [old]) fresh ((base ++ [old]) ++ suffix) =
      (base ++ [fresh]) ++ suffix := by
  have hit : (base ++ [old]).isPrefixOf ((base ++ [old]) ++ suffix) :=
    List.isPrefixOf_iff_prefix.mpr ⟨suffix, rfl⟩
  rw [rename, if_pos hit]
  simp

/-- Compare the observed alias as a whole. Agreement of the resolved
    names alone would also allow changing its lexical placement. -/
def check (old : Path) (fresh : String) (a b : Alias) :=
  decide (old ≠ [] ∧ edit old fresh a = b)

theorem checked (old : Path) (fresh : String) (a b : Alias)
    (ok : check old fresh a b = true) :
    path b = rename old fresh (path a) ∧ b.target = rename old fresh a.target := by
  obtain ⟨_, rfl⟩ := of_decide_eq_true ok
  exact resolved old fresh a

end DeclarationOwner
