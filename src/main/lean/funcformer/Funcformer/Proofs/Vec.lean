import Mathlib.Data.Matrix.Mul
import Mathlib.Algebra.BigOperators.Fin
import Funcformer.Instances

/-!
# Proofs about the vector instance

* `Vec n` is a lawful applicative (it is the Reader applicative on `Fin n`).
* Its counit is the finite sum `∑ i`, so the generic `dot` is Mathlib's
  `dotProduct` and the generic `mulMV` is `Matrix.mulVec`: the post's
  applicative rewrite of linear algebra agrees with ordinary linear algebra.
* Attention does not depend on the order of the keys and values, and
  self-attention, hence a whole block, is permutation-equivariant: permuting
  the input tokens permutes the output tokens the same way.
-/

namespace Funcformer

open Finset

namespace Vec
variable {n m : ℕ} {α β γ : Type}

@[simp] theorem get_map (f : α → β) (v : Vec n α) (i : Fin n) : (f <$> v).get i = f (v.get i) :=
  get_ofFn _ _

@[simp] theorem get_pure (a : α) (i : Fin n) : (pure a : Vec n α).get i = a :=
  get_ofFn _ _

@[simp] theorem get_seq (f : Vec n (α → β)) (x : Vec n α) (i : Fin n) :
    (f <*> x).get i = f.get i (x.get i) :=
  get_ofFn _ _

@[simp] theorem get_pair (a : Vec n α) (b : Vec n β) (i : Fin n) :
    (pair a b).get i = (a.get i, b.get i) := by
  simp [pair]

@[simp] theorem get_add [Add α] (v w : Vec n α) (i : Fin n) : (v + w).get i = v.get i + w.get i :=
  get_ofFn _ _

@[simp] theorem get_zero [Zero α] (i : Fin n) : (0 : Vec n α).get i = 0 :=
  get_ofFn _ _

instance : LawfulApplicative (Vec n) where
  map_const := rfl
  id_map v := by ext; simp
  comp_map f g v := by ext; simp
  seqLeft_eq _ _ := rfl
  seqRight_eq _ _ := rfl
  pure_seq g x := by ext; simp
  map_pure g x := by ext; simp
  seq_pure g x := by ext; simp
  seq_assoc x g h := by ext; simp

/-! ## The counit is the sum -/

theorem foldl_add_eq [AddCommMonoid α] (f : Fin n → α) (a : α) :
    Fin.foldl n (fun acc i => acc + f i) a = a + ∑ i, f i := by
  induction n generalizing a with
  | zero => simp
  | succ n ih =>
    rw [Fin.foldl_succ_last, ih (fun i => f i.castSucc), Fin.sum_univ_castSucc, add_assoc]

theorem sumFn_eq [AddCommMonoid α] (f : Fin n → α) : sumFn f = ∑ i, f i := by
  simp [sumFn, foldl_add_eq]

theorem sum_eq [AddCommMonoid α] (v : Vec n α) : sum v = ∑ i, v.get i := sumFn_eq _

theorem counit_eq [AddCommMonoid α] (v : Vec n α) : counit v = ∑ i, v.get i := sum_eq v

theorem foldl_get [Add α] {k : ℕ} (w : Fin k → Vec m α) (a : Vec m α) (j : Fin m) :
    (Fin.foldl k (fun acc i => acc + w i) a).get j
      = Fin.foldl k (fun acc i => acc + (w i).get j) (a.get j) := by
  induction k generalizing a with
  | zero => simp
  | succ k ih =>
    rw [Fin.foldl_succ_last, Fin.foldl_succ_last, get_add, ih (fun i => w i.castSucc)]

/-- Summing vectors is summing coordinates. -/
theorem get_sum [AddCommMonoid α] (w : Vec n (Vec m α)) (j : Fin m) :
    (sum w).get j = ∑ i, (w.get i).get j := by
  simp [sum, sumFn, foldl_get, foldl_add_eq]

/-! ## Agreement with Mathlib's linear algebra -/

/-- The generic `dot`, written with `pair` and the counit, is the dot product. -/
theorem dot_eq [CommSemiring α] (a b : Vec n α) : dot a b = a.get ⬝ᵥ b.get := by
  simp [dot, counit_eq, dotProduct]

/-- The generic `mulMV` is `Matrix.mulVec`. -/
theorem get_mulMV [CommSemiring α] (M : Vec m (Vec n α)) (v : Vec n α) (i : Fin m) :
    (mulMV M v).get i = Matrix.mulVec (Matrix.of fun i j => (M.get i).get j) v.get i := by
  simp [mulMV, dot_eq, Matrix.mulVec]

/-! ## Permutations -/

/-- Reorder a vector: `(perm σ v).get i = v.get (σ i)`. -/
def perm (σ : Equiv.Perm (Fin n)) (v : Vec n α) : Vec n α := ofFn fun i => v.get (σ i)

@[simp] theorem get_perm (σ : Equiv.Perm (Fin n)) (v : Vec n α) (i : Fin n) :
    (perm σ v).get i = v.get (σ i) := get_ofFn _ _

theorem map_perm (σ : Equiv.Perm (Fin n)) (f : α → β) (v : Vec n α) :
    f <$> perm σ v = perm σ (f <$> v) := by ext; simp

theorem pair_perm (σ : Equiv.Perm (Fin n)) (a : Vec n α) (b : Vec n β) :
    pair (perm σ a) (perm σ b) = perm σ (pair a b) := by ext <;> simp

theorem sum_perm [AddCommMonoid α] (σ : Equiv.Perm (Fin n)) (v : Vec n α) :
    sum (perm σ v) = sum v := by
  simp only [sum_eq, get_perm]
  exact Equiv.sum_comp σ v.get

theorem sum_perm_vec [AddCommMonoid α] (σ : Equiv.Perm (Fin n)) (w : Vec n (Vec m α)) :
    sum (perm σ w) = sum w := by
  ext j
  simp only [get_sum, get_perm]
  exact Equiv.sum_comp σ (fun i => (w.get i).get j)

end Vec

open Vec

section Attention
variable {p n dk dv : ℕ} {α : Type}

/-- The softmax commutes with reordering its inputs: the normaliser is a sum,
and a sum does not see the order. -/
theorem softmax_perm [AddCommMonoid α] [Div α] [Exp α] (scale : α) (σ : Equiv.Perm (Fin n))
    (v : Vec n α) : softmax scale (perm σ v) = perm σ (softmax scale v) := by
  have hz : counit ((fun x => Exp.exp (x / scale)) <$> perm σ v)
      = counit ((fun x => Exp.exp (x / scale)) <$> v) := by
    rw [Vec.map_perm]; exact sum_perm σ _
  simp only [softmax]
  rw [hz]
  ext i
  simp

/-- Attention does not see the order of the keys and values: reorder both the
same way and the output is unchanged. -/
theorem attention_perm_keys [CommSemiring α] (soft : Vec n α → Vec n α)
    (hsoft : ∀ (σ : Equiv.Perm (Fin n)) s, soft (perm σ s) = perm σ (soft s))
    (σ : Equiv.Perm (Fin n)) (qs : Vec p (Vec dk α)) (ks : Vec n (Vec dk α)) (vs : Vec n (Vec dv α)) :
    attention soft qs (perm σ ks) (perm σ vs) = attention soft qs ks vs := by
  ext i j
  simp only [attention, mulMM, mulMMT, get_map]
  rw [Vec.map_perm, hsoft, Vec.pair_perm, Vec.map_perm]
  exact congrArg (fun w : Vec dv α => w.get j) (sum_perm_vec σ _)

/-- Self-attention is permutation-equivariant: reorder the tokens and the
output is reordered the same way. -/
theorem attention_perm [CommSemiring α] (soft : Vec n α → Vec n α)
    (hsoft : ∀ (σ : Equiv.Perm (Fin n)) s, soft (perm σ s) = perm σ (soft s))
    (σ : Equiv.Perm (Fin n)) (qs ks : Vec n (Vec dk α)) (vs : Vec n (Vec dv α)) :
    attention soft (perm σ qs) (perm σ ks) (perm σ vs) = perm σ (attention soft qs ks vs) := by
  rw [attention_perm_keys soft hsoft]
  ext i j
  simp [attention, mulMM, mulMMT]

/-- A whole block is permutation-equivariant: a transformer without positional
information treats its input as a set of tokens, whatever container holds
them. -/
theorem Block.run_perm [CommSemiring α] {d k h : ℕ} (blk : Block (Vec d) (Vec k) (Vec h) α)
    (soft : Vec n α → Vec n α)
    (hsoft : ∀ (σ : Equiv.Perm (Fin n)) s, soft (perm σ s) = perm σ (soft s))
    (act : α → α) (σ : Equiv.Perm (Fin n)) (xs : Vec n (Vec d α)) :
    blk.run soft act (perm σ xs) = perm σ (blk.run soft act xs) := by
  simp only [Block.run, Vec.map_perm, attention_perm soft hsoft, Vec.pair_perm]

end Attention

end Funcformer
