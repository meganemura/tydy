/-!
The RBS resolver supplies the chosen target of each surviving type
reference. An explicit import must still refer to a declaration even
if a later clause takes precedence or the imported name is unused.
-/
namespace ImportSites

structure Snapshot where
  known : List String
  imports : List String
  sites : List (String × String)

def covers (a b : Snapshot) :=
  a.sites.all fun entry => b.sites.contains entry

def present (a : Snapshot) (names : List String) :=
  names.all fun name => a.known.contains name

def check (a b : Snapshot) : Bool :=
  let required := a.imports ++ a.sites.map Prod.snd
  decide ((a.sites.map Prod.fst).Nodup ∧ (b.sites.map Prod.fst).Nodup ∧ a.imports = b.imports) &&
    covers a b && covers b a && present a required && present b required

def Valid (s : Snapshot) : Prop :=
  (s.sites.map Prod.fst).Nodup ∧ (∀ name ∈ s.imports, name ∈ s.known) ∧
    ∀ site target, (site, target) ∈ s.sites → target ∈ s.known

/-- Every surviving site is matched by name, with the same existing
    target. Explicit directives remain in order and are checked even
    when they do not supply a target for any site. -/
theorem check_iff (a b : Snapshot) :
    check a b = true ↔ Valid a ∧ Valid b ∧ a.imports = b.imports ∧
      ∀ site target, (site, target) ∈ a.sites ↔ (site, target) ∈ b.sites := by
  simp only [check, covers, present, Valid, Bool.and_eq_true, decide_eq_true_eq,
    List.all_eq_true, List.contains_iff_mem, List.forall_mem_append, List.forall_mem_map]
  constructor
  · rintro ⟨⟨⟨⟨⟨one, two, eq⟩, ab⟩, ba⟩, ai, av⟩, bi, bv⟩
    exact ⟨⟨one, ai, fun s t h => av (s,t) h⟩,
      ⟨two, eq ▸ bi, fun s t h => bv (s,t) (ba _ h)⟩, eq, fun s t => ⟨ab _, ba _⟩⟩
  · rintro ⟨⟨one, ai, av⟩, ⟨two, bi, bv⟩, eq, both⟩
    exact ⟨⟨⟨⟨⟨one, two, eq⟩, fun p => (both p.1 p.2).mp⟩, fun p => (both p.1 p.2).mpr⟩,
      ai, fun p => av p.1 p.2⟩, eq.symm ▸ bi, fun p h => bv p.1 p.2 ((both _ _).mp h)⟩

/-- An accepted deletion was referenced by neither an effective use
    nor an explicit import in the surviving consumer. -/
theorem unreferenced (a b : Snapshot) (gone : String) (deleted : gone ∉ b.known)
    (ok : check a b = true) : gone ∉ a.imports ∧ ∀ site, (site, gone) ∉ a.sites := by
  obtain ⟨_, ⟨_, imports, targets⟩, eq, both⟩ := (check_iff a b).mp ok
  exact ⟨fun h => deleted (imports gone (eq ▸ h)),
    fun site h => deleted (targets site gone ((both _ _).mp h))⟩

end ImportSites
