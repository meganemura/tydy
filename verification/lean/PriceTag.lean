-- PriceTag#print_label
-- before.rb SHA256 44bd3c4ff9add72a0e30d3fc27013ec368592f5080376ef6317581c08fd46f98
-- before.rbs SHA256 aed4ee96a8bf02377e7c9dc39c7893abc9180bb2a4404007a129a60d7b9b4714
-- prepared.rb SHA256 6dcda2e49d70b282f2582937bb8056a8a11f7732efeceeacf0f31ce7fe2e7654
-- prepared.rbs SHA256 aed4ee96a8bf02377e7c9dc39c7893abc9180bb2a4404007a129a60d7b9b4714
-- after.rb SHA256 c7fa9d2f37ee1bf5dff31a8c1931295fbe3ecc1ecf6c1eb288f564ab7f871288
-- after.rbs SHA256 aed4ee96a8bf02377e7c9dc39c7893abc9180bb2a4404007a129a60d7b9b4714
import InlineLocal

namespace InlineProof
open SplitLocal

def original : Code :=
  .assign "text" "label" [⟨"strip", .none⟩]
    (.done "text" [⟨"upcase", .none⟩])
def prepared : Code :=
  .assign "text" "label" [⟨"strip", .none⟩]
    (.done "text" [⟨"upcase", .none⟩])
def rewritten : Code :=
  .done "label" [⟨"strip", .none⟩, ⟨"upcase", .none⟩]

theorem accepted : InlineLocal.check "label" original prepared rewritten = true := by decide

theorem preserves {V S E : Type} (send : Send V S E) (truthy : V → Bool) (input : V) (s : S) :
    ∃ outcome, run send truthy [("label", input)] s original = some outcome ∧
      run send truthy [("label", input)] s prepared = some outcome ∧
      run send truthy [("label", input)] s rewritten = some outcome :=
  InlineLocal.validated send truthy "label" input s original prepared rewritten accepted

end InlineProof
