import AtenModelProofs.Det
import Mathlib.Analysis.Real.Sqrt
import Mathlib.LinearAlgebra.Matrix.PosDef
import Mathlib.LinearAlgebra.Matrix.NonsingularInverse
import Mathlib.Algebra.Order.Star.Real

/-!
# Cholesky (`potrf`)

The model's `cholMat` over the reals, with `Real.sqrt` and `0 < a` for its
square root and positivity test. When it returns a factor, the factor is
lower triangular with a positive diagonal and `L·Lᵀ = A` (`cholMat_lower`),
or `Uᵀ·U = A` for the upper variant (`cholMat_upper`), for every symmetric `A`.
-/

namespace AtenModel.Linalg.Proofs

open Finset Matrix

noncomputable instance realOrder : PivotOrder ℝ := ⟨fun a b => decide (|b| < |a|)⟩

/-- The reals as the model's scalar with a square root. -/
noncomputable instance sqrtishReal : Sqrtish ℝ where
  toFieldish := fieldishOfField
  sqrt := Real.sqrt
  pos a := decide (0 < a)
  nonneg a := decide (0 ≤ a)

@[simp] theorem r_zero : (Fieldish.zero : ℝ) = 0 := rfl
@[simp] theorem r_one : (Fieldish.one : ℝ) = 1 := rfl
@[simp] theorem r_sqrt (a : ℝ) : Sqrtish.sqrt a = Real.sqrt a := rfl
@[simp] theorem r_pos (a : ℝ) : Sqrtish.pos a = decide (0 < a) := rfl
@[simp] theorem r_nonneg (a : ℝ) : Sqrtish.nonneg a = decide (0 ≤ a) := rfl
@[simp] theorem r_isZero (a : ℝ) : Fieldish.isZero a = decide (a = 0) := rfl

theorem r_foldl_sum (k : Nat) (f : Nat → ℝ) :
    (List.range k).foldl (fun s l => s + f l) Fieldish.zero = ∑ l ∈ range k, f l := by
  induction k with
  | zero => simp
  | succ k ih => rw [List.range_succ, List.foldl_append, ih, Finset.sum_range_succ]; rfl

theorem r_get_build (m n : Nat) (f : Nat → Nat → ℝ) {i j : Nat} (hi : i < m) (hj : j < n) :
    (Mat.build m n f).get i j = f i j := by
  simp [Mat.build, Mat.get, Array.getD_eq_getD_getElem?, hi, hj]

theorem r_wf_build (m n : Nat) (f : Nat → Nat → ℝ) : WF (Mat.build m n f) m n := by
  refine ⟨by simp [Mat.build], fun i hi => ?_⟩
  simp [Mat.build]

/-- What `potrf` knows after `j` columns. -/
structure CholInv (src : Nat → Nat → ℝ) (n j : Nat) (l : Mat ℝ) : Prop where
  wf : WF l n n
  zero : ∀ i t, i < n → t < n → (j ≤ t ∨ i < t) → l.get i t = 0
  diag : ∀ t < j, 0 < l.get t t
  eq : ∀ i t, t < j → t ≤ i → i < n → ∑ k ∈ range (t + 1), l.get i k * l.get t k = src i t

/-- The inner loop of column `j`: each row below `j` gets its entry in column `j`,
computed from columns before `j`, which the loop does not write. -/
theorem get_cholInner (src : Nat → Nat → ℝ) {n j : Nat} (hj : j < n) (r : ℝ) :
    ∀ (R : List Nat) (c : Mat ℝ), WF c n n → (∀ i ∈ R, j < i ∧ i < n) → R.Nodup → ∀ i' l',
      (R.foldl (fun l i => l.set i j ((src i j - (List.range j).foldl
          (fun s k => s + l.get i k * l.get j k) Fieldish.zero) * r)) c).get i' l' =
        if i' ∈ R ∧ l' = j then (src i' j - ∑ k ∈ range j, c.get i' k * c.get j k) * r else c.get i' l'
  | [], _, _, _, _, _, _ => by simp
  | x :: xs, c, hc, hR, hN, i', l' => by
    have hx := hR x (by simp)
    have hxs := (List.nodup_cons.1 hN).1
    rw [List.foldl_cons, get_cholInner src hj r xs _ (wf_set hc _ _ _) (fun i h => hR i (by simp [h]))
      (List.nodup_cons.1 hN).2]
    -- the step at `x` writes `(x, j)` only, and columns `< j` are what later steps read
    rw [r_foldl_sum]
    have hcol : ∀ i k, k < j → (c.set x j ((src x j - ∑ k ∈ range j, c.get x k * c.get j k) * r)).get i k =
        c.get i k := by
      intro i k hk
      rw [get_set c hc hx.2 hj]; simp [show k ≠ j by omega]
    by_cases h1 : i' ∈ xs ∧ l' = j
    · rw [if_pos h1, if_pos (by simp [h1.1, h1.2])]
      congr 2
      apply Finset.sum_congr rfl
      intro k hk; simp at hk; rw [hcol _ _ hk, hcol _ _ hk]
    · rw [if_neg h1, get_set c hc hx.2 hj]
      by_cases h2 : i' = x ∧ l' = j
      · obtain ⟨rfl, rfl⟩ := h2; simp [hxs]
      · rw [if_neg h2]
        rw [if_neg]
        simp only [List.mem_cons, not_and]
        intro h3 h4; rcases h3 with h3 | h3
        · exact h2 ⟨h3, h4⟩
        · exact h1 ⟨h3, h4⟩

theorem cholCol_inv (src : Nat → Nat → ℝ) {n j : Nat} (hj : j < n) {l l' : Mat ℝ}
    (hl : CholInv src n j l) (h : cholCol src n l j = some l') : CholInv src n (j + 1) l' := by
  unfold cholCol at h
  simp only [r_pos, r_one, r_sqrt, r_foldl_sum] at h
  split at h
  · exact absurd h (by simp)
  rename_i hpos
  simp only [Bool.not_eq_true', decide_eq_false_iff_not, not_not, Bool.not_eq_eq_eq_not, Bool.not_true,
    decide_eq_true_eq] at hpos
  set ajj := src j j - ∑ k ∈ range j, l.get j k * l.get j k with hajj
  have hpos' : 0 < ajj := by simpa using hpos
  set d := Real.sqrt ajj with hd
  have hd0 : 0 < d := Real.sqrt_pos.2 hpos'
  have hdd : d * d = ajj := Real.mul_self_sqrt hpos'.le
  set l1 := l.set j j d with hl1
  have hw1 : WF l1 n n := wf_set hl.wf _ _ _
  have hR : ∀ i ∈ List.range' (j + 1) (n - (j + 1)), j < i ∧ i < n := by
    intro i hi; simp [List.mem_range'_1] at hi; omega
  have hg := get_cholInner src hj (1 / d) _ l1 hw1 hR List.nodup_range'
  simp only [Option.some.injEq] at h
  simp only [r_foldl_sum] at hg
  rw [h] at hg
  have hl1g : ∀ i k, l1.get i k = if i = j ∧ k = j then d else l.get i k := fun i k =>
    get_set l hl.wf hj hj d i k
  have hmem : ∀ i, i ∈ List.range' (j + 1) (n - (j + 1)) ↔ j < i ∧ i < n := by
    intro i; simp [List.mem_range'_1]; omega
  -- the entries of the new factor
  have hcolK : ∀ i k, k ≠ j → l'.get i k = l.get i k := by
    intro i k hkj; rw [hg, if_neg (by tauto), hl1g, if_neg (by tauto)]
  have hS : ∀ i, ∑ k ∈ range j, l1.get i k * l1.get j k = ∑ k ∈ range j, l.get i k * l.get j k := by
    intro i; apply Finset.sum_congr rfl; intro k hk; simp at hk
    rw [hl1g, hl1g, if_neg (by omega), if_neg (by omega)]
  have hjj : l'.get j j = d := by
    rw [hg, if_neg (by rw [hmem]; omega), hl1g, if_pos ⟨rfl, rfl⟩]
  have hij : ∀ i, j < i → i < n → l'.get i j =
      (src i j - ∑ k ∈ range j, l.get i k * l.get j k) * (1 / d) := by
    intro i h1 h2; rw [hg, if_pos ⟨(hmem i).2 ⟨h1, h2⟩, rfl⟩, hS]
  have hlow : ∀ i, i < j → l'.get i j = l.get i j := by
    intro i h1; rw [hg, if_neg (by rw [hmem]; omega), hl1g, if_neg (by omega)]
  refine ⟨h ▸ wf_foldl _ (fun b x h => wf_set h _ _ _) _ _ hw1, ?_, ?_, ?_⟩
  · intro i t hi ht hz
    by_cases htj : t = j
    · subst htj
      rcases hz with hz | hz
      · omega
      · rw [hlow i hz]; exact hl.zero i t hi ht (Or.inl le_rfl)
    · rw [hcolK i t htj]; exact hl.zero i t hi ht (by omega)
  · intro t ht
    by_cases htj : t = j
    · subst htj; rw [hjj]; exact hd0
    · rw [hcolK t t htj]; exact hl.diag t (by omega)
  · intro i t ht hti hi
    by_cases htj : t < j
    · rw [← hl.eq i t htj hti hi]
      apply Finset.sum_congr rfl; intro k hk; simp at hk
      rw [hcolK i k (by omega), hcolK t k (by omega)]
    · have : t = j := by omega
      subst this
      rw [Finset.sum_range_succ, hjj]
      have e : ∑ k ∈ range t, l'.get i k *
          l'.get t k =
          ∑ k ∈ range t, l.get i k * l.get t k :=
        Finset.sum_congr rfl (fun k hk => by simp at hk; rw [hcolK i k (by omega), hcolK t k (by omega)])
      rw [e]
      by_cases hit : i = t
      · subst hit; rw [hjj, hdd, hajj]; ring
      · rw [hij i (by omega) hi]; field_simp; ring

/-- The fold of `cholMat`: whenever it has a factor after `J` columns, the
invariant holds. -/
theorem cholFold_inv (src : Nat → Nat → ℝ) (n : Nat) :
    ∀ J ≤ n, ∀ L, (List.range J).foldl (fun o j => o.bind (cholCol src n · j))
      (some (Mat.build n n fun _ _ => Fieldish.zero)) = some L → CholInv src n J L := by
  intro J
  induction J with
  | zero =>
    intro _ L h
    simp only [List.range_zero, List.foldl_nil, Option.some.injEq] at h
    subst h
    refine ⟨r_wf_build _ _ _, fun i t hi ht _ => by rw [r_get_build _ _ _ hi ht]; rfl,
      fun t ht => absurd ht (Nat.not_lt_zero _), fun i t ht => absurd ht (Nat.not_lt_zero _)⟩
  | succ J ih =>
    intro hJ L h
    rw [List.range_succ, List.foldl_append, List.foldl_cons, List.foldl_nil] at h
    cases ho : (List.range J).foldl (fun o j => o.bind (cholCol src n · j))
        (some (Mat.build n n fun _ _ => Fieldish.zero)) with
    | none => rw [ho] at h; simp at h
    | some l =>
      rw [ho] at h
      exact cholCol_inv src (by omega) (ih (by omega) l ho) h

/-- `L·Lᵀ`, entry by entry, from the invariant at `n`. -/
theorem chol_mul (src : Nat → Nat → ℝ) {n : Nat} {L : Mat ℝ} (hL : CholInv src n n L) {i t : Nat}
    (hi : i < n) (ht : t < n) (hti : t ≤ i) :
    ∑ k ∈ range n, L.get i k * L.get t k = src i t := by
  rw [← hL.eq i t ht hti hi]
  symm; apply Finset.sum_subset
  · intro k hk; simp at hk ⊢; omega
  · intro k hk hk'; simp at hk hk'
    rw [hL.zero t k ht hk (Or.inr (by omega)), mul_zero]

theorem r_toM_transpose (a : Mat ℝ) (n : Nat) : toM (a.transpose n n) n n = (toM a n n)ᵀ := by
  ext i j
  simp only [toM, Mat.transpose, Matrix.of_apply, transpose_apply]
  rw [r_get_build _ _ _ i.2 j.2]

/-- **Cholesky is sound**: when `potrf` returns a factor of a symmetric real
matrix, it is lower triangular with a positive diagonal, and `L·Lᵀ = A`. -/
theorem cholMat_lower {A L : Mat ℝ} {n : Nat} (hsym : ∀ i t, i < n → t < n → A.get i t = A.get t i)
    (h : cholMat A n false = some L) :
    toM L n n * (toM L n n)ᵀ = toM A n n ∧ (∀ i t : Fin n, i < t → toM L n n i t = 0) ∧
      ∀ i : Fin n, 0 < toM L n n i i := by
  unfold cholMat at h
  simp only [Bool.false_eq_true, if_false, Option.map_eq_some_iff] at h
  obtain ⟨l, hf, rfl⟩ := h
  have hI := cholFold_inv _ n n le_rfl l hf
  refine ⟨?_, fun i t hit => hI.zero i t i.2 t.2 (Or.inr hit), fun i => hI.diag i i.2⟩
  ext i t
  simp only [Matrix.mul_apply, transpose_apply, toM, Matrix.of_apply]
  rw [Fin.sum_univ_eq_sum_range (fun k => l.get i k * l.get t k) n]
  by_cases hti : (t : Nat) ≤ i
  · rw [chol_mul _ hI i.2 t.2 hti]
  · rw [show ∑ k ∈ range n, l.get i k * l.get t k = ∑ k ∈ range n, l.get t k * l.get i k from
      Finset.sum_congr rfl (fun _ _ => mul_comm _ _), chol_mul _ hI t.2 i.2 (by omega)]
    exact hsym t i t.2 i.2

/-- The upper variant: `U` upper triangular with a positive diagonal, and `Uᵀ·U = A`. -/
theorem cholMat_upper {A U : Mat ℝ} {n : Nat} (hsym : ∀ i t, i < n → t < n → A.get i t = A.get t i)
    (h : cholMat A n true = some U) :
    (toM U n n)ᵀ * toM U n n = toM A n n ∧ (∀ i t : Fin n, t < i → toM U n n i t = 0) ∧
      ∀ i : Fin n, 0 < toM U n n i i := by
  unfold cholMat at h
  simp only [if_true, Option.map_eq_some_iff] at h
  obtain ⟨l, hf, rfl⟩ := h
  have hI := cholFold_inv _ n n le_rfl l hf
  rw [r_toM_transpose, transpose_transpose]
  refine ⟨?_, fun i t hit => hI.zero t i t.2 i.2 (Or.inr hit), fun i => hI.diag i i.2⟩
  ext i t
  simp only [Matrix.mul_apply, transpose_apply, toM, Matrix.of_apply]
  rw [Fin.sum_univ_eq_sum_range (fun k => l.get i k * l.get t k) n]
  by_cases hti : (t : Nat) ≤ i
  · rw [chol_mul _ hI i.2 t.2 hti]; exact hsym t i t.2 i.2
  · rw [show ∑ k ∈ range n, l.get i k * l.get t k = ∑ k ∈ range n, l.get t k * l.get i k from
      Finset.sum_congr rfl (fun _ _ => mul_comm _ _), chol_mul _ hI t.2 i.2 (by omega)]

/-! ## Completeness: a positive definite matrix always has a factor -/

/-- After `j` columns, the leading `(j+1) × (j+1)` block of a symmetric `A` is
`Lⱼ·Lⱼᵀ` plus the pivot `aⱼⱼ` in its corner. -/
theorem chol_block (src : Nat → Nat → ℝ) {n j : Nat} {l : Mat ℝ} (hl : CholInv src n j l) (hj : j < n)
    (hsym : ∀ a b, a < n → b < n → src a b = src b a) {a b : Nat} (ha : a ≤ j) (hb : b ≤ j) :
    src a b = ∑ k ∈ range j, l.get a k * l.get b k +
      (if a = j ∧ b = j then src j j - ∑ k ∈ range j, l.get j k * l.get j k else 0) := by
  -- the sum over `k ≤ t` is the sum over `k < j` when the shorter row is `t < j`
  have ext : ∀ a t, t < j → t ≤ a → a < n →
      ∑ k ∈ range (t + 1), l.get a k * l.get t k = ∑ k ∈ range j, l.get a k * l.get t k := by
    intro a t ht hta han
    apply Finset.sum_subset
    · intro k hk; simp at hk ⊢; omega
    · intro k hk hk'; simp at hk hk'
      rw [hl.zero t k (by omega) (by omega) (Or.inr (by omega)), mul_zero]
  by_cases hab : a = j ∧ b = j
  · obtain ⟨rfl, rfl⟩ := hab; simp
  · rw [if_neg hab, add_zero]
    by_cases hba : b ≤ a
    · have hbj : b < j := by omega
      rw [← hl.eq a b hbj hba (by omega), ext a b hbj hba (by omega)]
    · have haj : a < j := by omega
      rw [hsym a b (by omega) (by omega), ← hl.eq b a haj (by omega) (by omega), ext b a haj (by omega) (by omega)]
      exact Finset.sum_congr rfl (fun _ _ => mul_comm _ _)

/-- **The pivot is positive** at every column of a positive definite matrix:
otherwise the vector `x = (w, 1, 0, …)` with `Lⱼᵀ·w = −(row j of L)` would have
`xᵀ·A·x = aⱼⱼ ≤ 0`. -/
theorem chol_pivot_pos {A : Mat ℝ} {src : Nat → Nat → ℝ} {n j : Nat} {l : Mat ℝ}
    (hsrc : ∀ i t, i < n → t < n → src i t = A.get i t) (hA : (toM A n n).PosDef) (hj : j < n)
    (hl : CholInv src n j l) :
    0 < src j j - ∑ k ∈ range j, l.get j k * l.get j k := by
  have hsymA : ∀ a b, a < n → b < n → A.get a b = A.get b a := by
    intro a b ha hb
    have := congrFun (congrFun hA.isHermitian.eq ⟨b, hb⟩) ⟨a, ha⟩
    simpa [toM] using this
  have hsym : ∀ a b, a < n → b < n → src a b = src b a := by
    intro a b ha hb; rw [hsrc a b ha hb, hsrc b a hb ha, hsymA a b ha hb]
  set ajj := src j j - ∑ k ∈ range j, l.get j k * l.get j k with hajj
  -- `w` with `∑ₐ L[a, k]·w[a] = −L[j, k]` for `k < j`
  set M : Matrix (Fin j) (Fin j) ℝ := Matrix.of fun a k => l.get a k
  have hMdet : M.det ≠ 0 := by
    rw [det_of_isLowerTriangular]
    · exact Finset.prod_ne_zero_iff.2 fun i _ => (hl.diag i i.2).ne'
    · intro a k hak; exact hl.zero a k (by omega) (by omega) (Or.inr hak)
  obtain ⟨w, hw⟩ := (Matrix.mulVec_surjective_iff_isUnit (A := Mᵀ)).2
    (by rw [Matrix.isUnit_iff_isUnit_det, det_transpose]; exact hMdet.isUnit) (fun k => -l.get j k)
  set X : Nat → ℝ := fun a => if h : a < j then w ⟨a, h⟩ else if a = j then 1 else 0
  have hu : ∀ k < j, ∑ a ∈ range (j + 1), X a * l.get a k = 0 := by
    intro k hk
    rw [Finset.sum_range_succ, ← Fin.sum_univ_eq_sum_range (fun x => X x * l.get x k)]
    have e := congrFun hw ⟨k, hk⟩
    simp only [Matrix.mulVec, dotProduct, transpose_apply, M, Matrix.of_apply] at e
    have hXj : X j = 1 := by simp [X]
    rw [hXj, one_mul]
    have : ∑ i : Fin j, X i * l.get i k = ∑ i : Fin j, l.get i k * w i :=
      Finset.sum_congr rfl (fun i _ => by simp [X, i.2, mul_comm])
    rw [this, e]; ring
  -- `xᵀ·A·x` over the leading block
  have hq : ∑ a ∈ range n, ∑ b ∈ range n, X a * A.get a b * X b = ajj := by
    have hz : ∀ a, j < a → X a = 0 := by intro a h; simp [X, show ¬ a < j by omega, show a ≠ j by omega]
    have trunc : ∀ f : Nat → ℝ, (∀ a, j < a → f a = 0) → ∑ a ∈ range n, f a = ∑ a ∈ range (j + 1), f a := by
      intro f hf; symm; apply Finset.sum_subset
      · intro a ha; simp at ha ⊢; omega
      · intro a _ ha; simp at ha; exact hf a (by omega)
    rw [trunc _ (fun a ha => by simp [hz a ha])]
    rw [Finset.sum_congr rfl (fun a _ => trunc _ (fun b hb => by simp [hz b hb]))]
    have hblock : ∀ a ∈ range (j + 1), ∀ b ∈ range (j + 1), X a * A.get a b * X b =
        ∑ k ∈ range j, (X a * l.get a k) * (X b * l.get b k) +
          (if a = j ∧ b = j then ajj else 0) * X a * X b := by
      intro a ha b hb; simp at ha hb
      rw [← hsrc a b (by omega) (by omega), chol_block src hl hj hsym (by omega) (by omega), ← hajj]
      rw [mul_add, add_mul, Finset.mul_sum, Finset.sum_mul]
      congr 1
      · apply Finset.sum_congr rfl; intro k _; ring
      · ring
    rw [Finset.sum_congr rfl (fun a ha => Finset.sum_congr rfl (fun b hb => hblock a ha b hb))]
    simp only [Finset.sum_add_distrib]
    rw [Finset.sum_comm]
    have h1 : ∑ y ∈ range (j + 1), ∑ x ∈ range (j + 1), ∑ k ∈ range j,
        X x * l.get x k * (X y * l.get y k) = 0 := by
      apply Finset.sum_eq_zero; intro y _
      rw [Finset.sum_comm]
      apply Finset.sum_eq_zero; intro k hk; simp at hk
      rw [← Finset.sum_mul, hu k hk, zero_mul]
    have hXj : X j = 1 := by simp [X]
    rw [h1, zero_add, Finset.sum_eq_single j, Finset.sum_eq_single j]
    · simp [hXj]
    · intro b _ hb; simp [hb]
    · intro h; simp at h
    · intro a _ ha; apply Finset.sum_eq_zero; intro b _; simp [ha]
    · intro h; simp at h
  set x : Fin n → ℝ := fun a => X a
  have hx : x ≠ 0 := by
    intro h; have := congrFun h ⟨j, hj⟩; simp [x, X] at this
  have hpos := hA.dotProduct_mulVec_pos hx
  have e : star x ⬝ᵥ (toM A n n *ᵥ x) = ∑ a ∈ range n, ∑ b ∈ range n, X a * A.get a b * X b := by
    simp only [dotProduct, Matrix.mulVec, Pi.star_apply, star_trivial, toM, Matrix.of_apply, x]
    rw [← Fin.sum_univ_eq_sum_range (fun a => ∑ b ∈ range n, X a * A.get a b * X b)]
    apply Finset.sum_congr rfl; intro a _
    rw [← Fin.sum_univ_eq_sum_range (fun b => X a * A.get a b * X b), Finset.mul_sum]
    apply Finset.sum_congr rfl; intro b _; ring
  rw [e, hq] at hpos
  exact hpos

theorem cholFold_some {A : Mat ℝ} {src : Nat → Nat → ℝ} {n : Nat}
    (hsrc : ∀ i t, i < n → t < n → src i t = A.get i t) (hA : (toM A n n).PosDef) :
    ∀ J ≤ n, ∃ L, (List.range J).foldl (fun o j => o.bind (cholCol src n · j))
      (some (Mat.build n n fun _ _ => Fieldish.zero)) = some L := by
  intro J
  induction J with
  | zero => intro _; exact ⟨_, rfl⟩
  | succ J ih =>
    intro hJ
    obtain ⟨l, hl⟩ := ih (by omega)
    have hI := cholFold_inv src n J (by omega) l hl
    have hp := chol_pivot_pos hsrc hA (by omega) hI
    rw [List.range_succ, List.foldl_append, List.foldl_cons, List.foldl_nil, hl, Option.bind_some]
    unfold cholCol
    simp only [r_pos, r_foldl_sum]
    rw [if_neg (by simpa using hp)]
    exact ⟨_, rfl⟩

/-- **Cholesky is complete**: on a positive definite real matrix, `potrf` never
stops, in either variant. With `cholMat_lower`/`cholMat_upper`, it returns the
Cholesky factor. -/
theorem cholMat_posDef {A : Mat ℝ} {n : Nat} (hA : (toM A n n).PosDef) (upper : Bool) :
    ∃ L, cholMat A n upper = some L := by
  have hsymA : ∀ a b, a < n → b < n → A.get a b = A.get b a := by
    intro a b ha hb
    have := congrFun (congrFun hA.isHermitian.eq ⟨b, hb⟩) ⟨a, ha⟩
    simpa [toM] using this
  unfold cholMat
  obtain ⟨l, hl⟩ := cholFold_some (src := fun i j => if upper then A.get j i else A.get i j)
    (fun i t hi ht => by cases upper <;> simp [hsymA t i ht hi]) hA n le_rfl
  dsimp only
  rw [hl]; exact ⟨_, rfl⟩

/-- So for a symmetric real matrix, `linalg.cholesky` succeeds exactly when the
matrix is positive definite. -/
theorem cholMat_isSome_iff {A : Mat ℝ} {n : Nat} (hsym : ∀ i t, i < n → t < n → A.get i t = A.get t i) :
    (cholMat A n false).isSome ↔ (toM A n n).PosDef := by
  constructor
  · intro h
    obtain ⟨L, hL⟩ := Option.isSome_iff_exists.1 h
    obtain ⟨hmul, hlow, hdiag⟩ := cholMat_lower hsym hL
    rw [← hmul]
    -- `L·Lᵀ` with `L` invertible is positive definite
    have hdet : (toM L n n).det ≠ 0 := by
      rw [det_of_isLowerTriangular _ (fun i t hit => hlow i t hit)]
      exact Finset.prod_ne_zero_iff.2 fun i _ => (hdiag i).ne'
    have := Matrix.PosDef.mul_conjTranspose_self (toM L n n)
      (Matrix.vecMul_injective_iff_isUnit.2 ((Matrix.isUnit_iff_isUnit_det _).2 hdet.isUnit))
    simpa [Matrix.conjTranspose_eq_transpose_of_trivial] using this
  · intro h; obtain ⟨L, hL⟩ := cholMat_posDef h false; simp [hL]

end AtenModel.Linalg.Proofs
