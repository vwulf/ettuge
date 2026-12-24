import Mathlib.Algebra.Group.Defs
import ProofFormer.Instances

/-!
# Finite distributions form a lawful applicative

With weights in any monoid, `pure` (a point mass of weight `1`) and the
independent product (`<*>` multiplies weights) satisfy the applicative laws. The
laws hold on the nose, as lists, not just up to reordering or merging equal
outcomes.
-/

namespace ProofFormer.Dist

variable {p α β γ : Type}

@[ext] theorem ext {d e : Dist p α} (h : d.items = e.items) : d = e := by
  cases d; cases e; cases h; rfl

@[simp] theorem items_pure [One p] [Mul p] (a : α) : (pure a : Dist p α).items = [(a, 1)] := rfl

@[simp] theorem items_map [One p] [Mul p] (f : α → β) (d : Dist p α) :
    (f <$> d).items = d.items.map fun x => (f x.1, x.2) := rfl

@[simp] theorem items_seq [One p] [Mul p] (f : Dist p (α → β)) (x : Dist p α) :
    (f <*> x).items = f.items.flatMap fun g => x.items.map fun y => (g.1 y.1, g.2 * y.2) := rfl

instance instLawfulApplicative [Monoid p] : LawfulApplicative (Dist p) where
  map_const := rfl
  id_map d := by apply ext; simp
  comp_map f g d := by apply ext; simp
  seqLeft_eq _ _ := rfl
  seqRight_eq _ _ := rfl
  pure_seq g x := by apply ext; simp
  map_pure g x := by apply ext; simp
  seq_pure g x := by
    apply ext
    simp only [items_seq, items_pure, items_map, List.map_cons, List.map_nil, mul_one]
    induction g.items with
    | nil => rfl
    | cons a as ih => simp [ih]
  seq_assoc x g h := by
    apply ext
    simp [List.flatMap_assoc, List.flatMap_map, List.map_flatMap, mul_assoc, Function.comp_def]

end ProofFormer.Dist
