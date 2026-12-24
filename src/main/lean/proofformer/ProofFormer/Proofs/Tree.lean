import ProofFormer.Instances

/-!
# Trees form a lawful applicative

Pairing by common refinement (`Tree.zip`) satisfies the applicative laws. The
key fact is that refining three trees does not depend on the bracketing
(`zip_assoc`), which is the associativity coherence the post draws for `pair`.

Core Lean only.
-/

namespace ProofFormer.Tree

variable {α β γ δ : Type}

@[simp] theorem map_leaf (f : α → β) (a : α) : (leaf a).map f = leaf (f a) := rfl
@[simp] theorem map_node (f : α → β) (l r : Tree α) : (node l r).map f = node (l.map f) (r.map f) :=
  rfl

@[simp] theorem map_id' (t : Tree α) : t.map (fun x => x) = t := by
  induction t with
  | leaf a => rfl
  | node l r ihl ihr => simp [ihl, ihr]

@[simp] theorem map_map (f : α → β) (g : β → γ) (t : Tree α) : (t.map f).map g = t.map (g ∘ f) := by
  induction t with
  | leaf a => rfl
  | node l r ihl ihr => simp [ihl, ihr]

@[simp] theorem zip_leaf_left (a : α) (t : Tree β) : zip (leaf a) t = t.map (a, ·) := by
  cases t <;> rfl

@[simp] theorem zip_leaf_right (t : Tree α) (b : β) : zip t (leaf b) = t.map (·, b) := by
  cases t <;> rfl

@[simp] theorem zip_node_node (l r : Tree α) (l' r' : Tree β) :
    zip (node l r) (node l' r') = node (zip l l') (zip r r') := rfl

theorem zip_map_left (f : α → γ) (a : Tree α) (b : Tree β) :
    zip (a.map f) b = (zip a b).map (fun p => (f p.1, p.2)) := by
  induction a generalizing b with
  | leaf x => simp [Function.comp_def]
  | node l r ihl ihr =>
    cases b with
    | leaf y => simp [Function.comp_def]
    | node l' r' => simp [ihl, ihr]

theorem zip_map_right (f : β → γ) (a : Tree α) (b : Tree β) :
    zip a (b.map f) = (zip a b).map (fun p => (p.1, f p.2)) := by
  induction a generalizing b with
  | leaf x => simp [Function.comp_def]
  | node l r ihl ihr =>
    cases b with
    | leaf y => simp [Function.comp_def]
    | node l' r' => simp [ihl, ihr]

/-- Refining three trees does not depend on the bracketing. -/
theorem zip_assoc (a : Tree α) (b : Tree β) (c : Tree γ) :
    zip a (zip b c) = (zip (zip a b) c).map (fun p => (p.1.1, (p.1.2, p.2))) := by
  induction a generalizing b c with
  | leaf x => simp [zip_map_left, Function.comp_def]
  | node l r ihl ihr =>
    cases b with
    | leaf y =>
      rw [zip_leaf_left, zip_leaf_right, zip_map_right, zip_map_left, map_map]
      rfl
    | node l' r' =>
      cases c with
      | leaf z => simp [zip_map_right, Function.comp_def]
      | node l'' r'' => simp [ihl, ihr]

instance instLawfulApplicative : LawfulApplicative Tree where
  map_const := rfl
  id_map t := map_id' t
  comp_map f g t := (map_map f g t).symm
  seqLeft_eq _ _ := rfl
  seqRight_eq _ _ := rfl
  pure_seq g x := by
    show (zip (leaf g) x).map _ = x.map g
    simp [Function.comp_def]
  map_pure g x := rfl
  seq_pure g x := by
    show (zip g (leaf x)).map _ = g.map _
    simp [Function.comp_def]
  seq_assoc x g h := by
    show (zip h ((zip g x).map _)).map _ = (zip ((zip (h.map _) g).map _) x).map _
    simp only [zip_map_left, zip_map_right, map_map, zip_assoc]
    rfl

end ProofFormer.Tree
