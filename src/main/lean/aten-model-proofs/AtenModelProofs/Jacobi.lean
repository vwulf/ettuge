import AtenModelProofs.QR

/-!
# Jacobi `eigh` and one-sided Jacobi `svd`

Over ℝ, with tolerance 0. Each Jacobi step multiplies by a plane rotation
`J` (`Jᵀ·J = I`). For `eigh`, the working matrix stays `Vᵀ·S·V` with `V`
orthogonal (`eighSweeps_inv`); for `svd`, the working matrix stays `A·V`
(`hestenesSweeps_inv`). If the loop stops because a sweep rotated nothing,
`Vᵀ·S·V` is diagonal and the columns of `A·V` are orthogonal
(`eighSweeps_diag`, `hestenesSweeps_orth`).
-/

namespace AtenModel.Linalg.Proofs

open Finset Matrix

/-- The reals as the Jacobi scalar, with tolerance 0. -/
noncomputable instance jacobishReal : Jacobish ℝ where
  toSqrtish := sqrtishReal
  abs a := |a|
  lt a b := decide (a < b)
  le a b := decide (a ≤ b)
  tolEigh := 0
  tolSvd := 0

@[simp] theorem j_abs (a : ℝ) : Jacobish.abs a = |a| := rfl
@[simp] theorem j_lt (a b : ℝ) : Jacobish.lt a b = decide (a < b) := rfl
@[simp] theorem j_le (a b : ℝ) : Jacobish.le a b = decide (a ≤ b) := rfl
@[simp] theorem j_tolEigh : (Jacobish.tolEigh : ℝ) = 0 := rfl
@[simp] theorem j_tolSvd : (Jacobish.tolSvd : ℝ) = 0 := rfl

theorem foldl_inv {σ τ : Type} (P : σ → Prop) (f : σ → τ → σ) (hf : ∀ s x, P s → P (f s x)) :
    ∀ (L : List τ) (s : σ), P s → P (L.foldl f s)
  | [], _, h => h
  | x :: xs, s, h => foldl_inv P f hf xs (f s x) (hf s x h)

theorem foldl_inv_mem {σ τ : Type} (P : σ → Prop) (f : σ → τ → σ) :
    ∀ (L : List τ), (∀ s x, x ∈ L → P s → P (f s x)) → ∀ (s : σ), P s → P (L.foldl f s)
  | [], _, _, h => h
  | x :: xs, hf, s, h =>
    foldl_inv_mem P f xs (fun s y hy hs => hf s y (by simp [hy]) hs) (f s x) (hf s x (by simp) h)

theorem wf_eye (n : Nat) : WF (Mat.eye n : Mat ℝ) n n := r_wf_build _ _ _

theorem toM_eye (n : Nat) : toM (Mat.eye n : Mat ℝ) n n = 1 := by
  ext i j; simp [toM, Mat.eye, r_get_build _ _ _ i.2 j.2, Matrix.one_apply, Fin.ext_iff]

theorem mem_sweepPairs {n : Nat} {pq : Nat × Nat} (h : pq ∈ sweepPairs n) : pq.1 < pq.2 ∧ pq.2 < n := by
  simp [sweepPairs] at h; obtain ⟨p, hp, q, ⟨h1, h2⟩, rfl⟩ := h; simp; omega

/-! ## Plane rotations -/

/-- The rotation in the `(p, q)` plane: column `p` becomes `c·eₚ − s·e_q`,
column `q` becomes `s·eₚ + c·e_q`. -/
def Jm (n p q : Nat) (c s : ℝ) : Matrix (Fin n) (Fin n) ℝ :=
  Matrix.of fun i j => if (i : Nat) = p ∧ (j : Nat) = p then c else if (i : Nat) = q ∧ (j : Nat) = q then c
    else if (i : Nat) = p ∧ (j : Nat) = q then s else if (i : Nat) = q ∧ (j : Nat) = p then -s
    else if i = j then 1 else 0

theorem mul_Jm {k n p q : Nat} (hp : p < n) (hq : q < n) (hpq : p ≠ q) (c s : ℝ)
    (X : Matrix (Fin k) (Fin n) ℝ) (r : Fin k) (j : Fin n) :
    (X * Jm n p q c s) r j = if (j : Nat) = p then c * X r ⟨p, hp⟩ - s * X r ⟨q, hq⟩
      else if (j : Nat) = q then s * X r ⟨p, hp⟩ + c * X r ⟨q, hq⟩ else X r j := by
  have hne : (⟨p, hp⟩ : Fin n) ≠ ⟨q, hq⟩ := fun e => hpq (congrArg Fin.val e)
  rw [Matrix.mul_apply]
  by_cases hjp : (j : Nat) = p
  · rw [if_pos hjp, Fintype.sum_eq_add _ _ hne]
    · simp [Jm, hjp, hpq, Ne.symm hpq]; ring
    · rintro x ⟨h1, h2⟩
      have h1' : (x : Nat) ≠ p := fun e => h1 (Fin.ext e)
      have h2' : (x : Nat) ≠ q := fun e => h2 (Fin.ext e)
      simp [Jm, hjp, h1', h2', hpq]; intro e; exfalso; exact h1' (by rw [e]; exact hjp)
  by_cases hjq : (j : Nat) = q
  · rw [if_neg hjp, if_pos hjq, Fintype.sum_eq_add _ _ hne]
    · simp [Jm, hjq, hpq, Ne.symm hpq]; ring
    · rintro x ⟨h1, h2⟩
      have h1' : (x : Nat) ≠ p := fun e => h1 (Fin.ext e)
      have h2' : (x : Nat) ≠ q := fun e => h2 (Fin.ext e)
      simp [Jm, hjq, h1', h2']; intro e; exfalso; exact h2' (by rw [e]; exact hjq)
  · rw [if_neg hjp, if_neg hjq, Fintype.sum_eq_single j]
    · simp [Jm, hjp, hjq]
    · intro x hx
      simp [Jm, hjp, hjq, hx]

theorem Jt_mul {k n p q : Nat} (hp : p < n) (hq : q < n) (hpq : p ≠ q) (c s : ℝ)
    (Y : Matrix (Fin n) (Fin k) ℝ) (i : Fin n) (j : Fin k) :
    ((Jm n p q c s)ᵀ * Y) i j = if (i : Nat) = p then c * Y ⟨p, hp⟩ j - s * Y ⟨q, hq⟩ j
      else if (i : Nat) = q then s * Y ⟨p, hp⟩ j + c * Y ⟨q, hq⟩ j else Y i j := by
  rw [← Matrix.transpose_apply ((Jm n p q c s)ᵀ * Y), Matrix.transpose_mul, Matrix.transpose_transpose,
    mul_Jm hp hq hpq]
  simp [Matrix.transpose_apply]

theorem Jm_orth {n p q : Nat} (hp : p < n) (hq : q < n) (hpq : p ≠ q) {c s : ℝ} (h : c * c + s * s = 1) :
    (Jm n p q c s)ᵀ * Jm n p q c s = 1 := by
  ext i j
  rw [Jt_mul hp hq hpq]
  simp only [Jm, Matrix.of_apply, Matrix.one_apply, Fin.ext_iff]
  have hqp : q ≠ p := Ne.symm hpq
  by_cases hip : (i : Nat) = p
  · by_cases hjp : (j : Nat) = p
    · simp [hip, hjp, hpq, hqp]; linarith
    by_cases hjq : (j : Nat) = q
    · simp [hip, hjp, hjq, hpq, hqp]; ring
    · simp [hip, hjp, hjq, hpq, hqp, Ne.symm hjp]; intro e; exact absurd e.symm hjq
  by_cases hiq : (i : Nat) = q
  · by_cases hjp : (j : Nat) = p
    · simp [hiq, hjp, hpq, hqp]; ring
    by_cases hjq : (j : Nat) = q
    · simp [hiq, hjp, hjq, hpq, hqp]; linarith
    · simp [hiq, hjp, hjq, hpq, hqp, Ne.symm hjq]; intro e; exact absurd e.symm hjp
  · by_cases hjp : (j : Nat) = p
    · simp [hip, hiq, hjp, hpq, hqp]
    by_cases hjq : (j : Nat) = q
    · simp [hip, hiq, hjp, hjq, hpq, hqp]
    · simp [hip, hiq, hjp, hjq]

/-! ## The model's column rotation -/

theorem get_rotCols {x : Mat ℝ} {k N p q : Nat} (hx : WF x k N) (hp : p < N) (hq : q < N) (hpq : p ≠ q)
    (c s : ℝ) {r : Nat} (hr : r < k) (i j : Nat) :
    (rotCols p q c s x r).get i j =
      if i = r ∧ j = p then c * x.get r p - s * x.get r q
      else if i = r ∧ j = q then s * x.get r p + c * x.get r q else x.get i j := by
  unfold rotCols
  rw [get_set _ (wf_set hx _ _ _) hr hq, get_set _ hx hr hp]
  by_cases h1 : i = r ∧ j = p
  · rw [if_neg (by omega), if_pos h1, if_pos h1]
  · by_cases h2 : i = r ∧ j = q
    · rw [if_pos h2, if_neg h1, if_pos h2]
    · rw [if_neg h2, if_neg h1, if_neg h1, if_neg h2]

theorem wf_rotCols {x : Mat ℝ} {k N : Nat} (hx : WF x k N) (p q : Nat) (c s : ℝ) (r : Nat) :
    WF (rotCols p q c s x r) k N := wf_set (wf_set hx _ _ _) _ _ _

theorem get_rotCols_fold {k N p q : Nat} (hp : p < N) (hq : q < N) (hpq : p ≠ q) (c s : ℝ) :
    ∀ (L : List Nat) (x : Mat ℝ), WF x k N → (∀ r ∈ L, r < k) → L.Nodup → ∀ i j,
      (L.foldl (rotCols p q c s) x).get i j =
        if i ∈ L ∧ j = p then c * x.get i p - s * x.get i q
        else if i ∈ L ∧ j = q then s * x.get i p + c * x.get i q else x.get i j
  | [], _, _, _, _, i, j => by simp
  | r :: L, x, hx, hL, hN, i, j => by
    have hr := hL r (by simp)
    have hrL := (List.nodup_cons.1 hN).1
    rw [List.foldl_cons, get_rotCols_fold hp hq hpq c s L _ (wf_rotCols hx _ _ _ _ _)
      (fun r h => hL r (by simp [h])) (List.nodup_cons.1 hN).2]
    simp only [get_rotCols hx hp hq hpq c s hr, List.mem_cons]
    by_cases hiL : i ∈ L
    · have hir : i ≠ r := fun e => hrL (e ▸ hiL)
      simp [hiL, hir, hpq, Ne.symm hpq]
    · by_cases hir : i = r
      · subst hir; simp [hiL]
      · simp [hiL, hir]

theorem toM_rotCols_fold {x : Mat ℝ} {k N p q : Nat} (hx : WF x k N) (hp : p < N) (hq : q < N) (hpq : p ≠ q)
    (c s : ℝ) : toM ((List.range k).foldl (rotCols p q c s) x) k N = toM x k N * Jm N p q c s := by
  ext i j
  rw [mul_Jm hp hq hpq]
  simp only [toM, Matrix.of_apply]
  rw [get_rotCols_fold hp hq hpq c s _ x hx (fun r h => by simpa using h) List.nodup_range]
  simp [i.2]

theorem wf_rotCols_fold {x : Mat ℝ} {k N : Nat} (hx : WF x k N) (p q : Nat) (c s : ℝ) (L : List Nat) :
    WF (L.foldl (rotCols p q c s) x) k N := wf_foldl _ (fun b r h => wf_rotCols h p q c s r) L x hx

/-! ## One-sided Jacobi (`svd`) -/

/-- What `hestenes` keeps: `G = A·V` with `V` orthogonal. -/
structure HInv (A : Mat ℝ) (m n : Nat) (st : Mat ℝ × Mat ℝ × Bool) : Prop where
  wfg : WF st.1 m n
  wfv : WF st.2.1 n n
  eq : toM st.1 m n = toM A m n * toM st.2.1 n n
  orth : (toM st.2.1 n n)ᵀ * toM st.2.1 n n = 1

theorem rot_cs (t : ℝ) : (1 / Real.sqrt (1 + t * t)) * (1 / Real.sqrt (1 + t * t)) +
    (1 / Real.sqrt (1 + t * t) * t) * (1 / Real.sqrt (1 + t * t) * t) = 1 := by
  have h0 : 0 < 1 + t * t := by nlinarith [mul_self_nonneg t]
  have hs := Real.mul_self_sqrt h0.le
  have hpos := Real.sqrt_pos.2 h0
  have hs2 : Real.sqrt (1 + t ^ 2) ^ 2 = 1 + t ^ 2 := Real.sq_sqrt (by positivity)
  field_simp
  linarith

theorem hestenes_rot {A : Mat ℝ} {m n : Nat} {st : Mat ℝ × Mat ℝ × Bool} (h : HInv A m n st)
    {p q : Nat} (hpq : p < q ∧ q < n) (t : ℝ) :
    HInv A m n ((List.range m).foldl (rotCols p q (1 / Real.sqrt (1 + t * t)) (1 / Real.sqrt (1 + t * t) * t)) st.1,
      (List.range n).foldl (rotCols p q (1 / Real.sqrt (1 + t * t)) (1 / Real.sqrt (1 + t * t) * t)) st.2.1, true) := by
  obtain ⟨wfg, wfv, heq, horth⟩ := h
  have hp : p < n := by omega
  have hne : p ≠ q := by omega
  refine ⟨wf_rotCols_fold wfg _ _ _ _ _, wf_rotCols_fold wfv _ _ _ _ _, ?_, ?_⟩
  · simp only
    rw [toM_rotCols_fold wfg hp hpq.2 hne, toM_rotCols_fold wfv hp hpq.2 hne, heq, Matrix.mul_assoc]
  · simp only
    rw [toM_rotCols_fold wfv hp hpq.2 hne, Matrix.transpose_mul, Matrix.mul_assoc, ← Matrix.mul_assoc _ (toM _ n n),
      horth, Matrix.one_mul, Jm_orth hp hpq.2 hne (rot_cs _)]

theorem hestenesStep_inv {A : Mat ℝ} {m n : Nat} {st : Mat ℝ × Mat ℝ × Bool} (h : HInv A m n st)
    {pq : Nat × Nat} (hpq : pq.1 < pq.2 ∧ pq.2 < n) : HInv A m n (hestenesStep m n st pq) := by
  unfold hestenesStep
  dsimp only
  split_ifs
  · exact h
  · exact hestenes_rot h hpq _
  · exact hestenes_rot h hpq _

/-- **`svd`'s invariant**: after any number of sweeps, `G = A·V` with `Vᵀ·V = I`. -/
theorem hestenesSweeps_inv {A : Mat ℝ} {m n : Nat} (hA : WF A m n) : HInv A m n (hestenesSweeps A m n) := by
  unfold hestenesSweeps
  apply foldl_inv
  · intro st _ h
    split_ifs
    · exact h
    · have := foldl_inv_mem (HInv A m n) (hestenesStep m n) (sweepPairs n)
        (fun st pq hm h => hestenesStep_inv h (mem_sweepPairs hm)) (st.1, st.2.1, false)
        ⟨h.wfg, h.wfv, h.eq, h.orth⟩
      exact ⟨this.wfg, this.wfv, this.eq, this.orth⟩
  · exact ⟨hA, wf_eye n, by rw [toM_eye, Matrix.mul_one], by rw [toM_eye, Matrix.transpose_one, Matrix.mul_one]⟩

theorem pair_mem_sweepPairs {n p q : Nat} (hpq : p < q) (hq : q < n) : (p, q) ∈ sweepPairs n := by
  simp [sweepPairs]; omega

theorem colDot_eq (g : Mat ℝ) (m p q : Nat) : colDot g m p q = ∑ r ∈ range m, g.get r p * g.get r q :=
  r_foldl_sum m _

theorem hestenesStep_flag {m n : Nat} {st : Mat ℝ × Mat ℝ × Bool} (h : st.2.2 = true) (pq : Nat × Nat) :
    (hestenesStep m n st pq).2.2 = true := by
  unfold hestenesStep; dsimp only; split_ifs <;> simp [h]

theorem hestenes_fold_flag {m n : Nat} :
    ∀ (L : List (Nat × Nat)) (st : Mat ℝ × Mat ℝ × Bool), st.2.2 = true → (L.foldl (hestenesStep m n) st).2.2 = true :=
  fun L st h => foldl_inv (fun st : Mat ℝ × Mat ℝ × Bool => st.2.2 = true) _ (fun s x h => hestenesStep_flag h x) L st h

/-- A sweep that rotates nothing leaves the state alone, and found every pair orthogonal. -/
theorem hestenes_fold_still {m n : Nat} :
    ∀ (L : List (Nat × Nat)) (g v : Mat ℝ), (L.foldl (hestenesStep m n) (g, v, false)).2.2 = false →
      L.foldl (hestenesStep m n) (g, v, false) = (g, v, false) ∧ ∀ pq ∈ L, colDot g m pq.1 pq.2 = 0
  | [], _, _, _ => by simp
  | x :: L, g, v, h => by
    rw [List.foldl_cons] at h ⊢
    have key : (hestenesStep m n (g, v, false) x = (g, v, false) ∧ colDot g m x.1 x.2 = 0) ∨
        (hestenesStep m n (g, v, false) x).2.2 = true := by
      unfold hestenesStep; dsimp only
      split_ifs with hc
      · left; refine ⟨rfl, ?_⟩
        simp only [r_isZero, j_le, j_abs, j_tolSvd, zero_mul, Bool.or_eq_true, decide_eq_true_eq] at hc
        rcases hc with hc | hc
        · exact hc
        · exact abs_nonpos_iff.1 hc
      all_goals right; rfl
    have hx : hestenesStep m n (g, v, false) x = (g, v, false) ∧ colDot g m x.1 x.2 = 0 := by
      rcases key with k | k
      · exact k
      · have := hestenes_fold_flag (m := m) (n := n) L _ k; rw [this] at h; exact absurd h (by simp)
    rw [hx.1] at h ⊢
    obtain ⟨h1, h2⟩ := hestenes_fold_still L g v h
    refine ⟨h1, ?_⟩
    intro pq hpq; simp at hpq; rcases hpq with rfl | hpq
    · exact hx.2
    · exact h2 pq hpq

/-- **`svd` at convergence**: if the loop stopped because a sweep rotated
nothing, the columns of `G = A·V` are pairwise orthogonal. -/
theorem hestenesSweeps_orth (A : Mat ℝ) (m n : Nat) (hstop : (hestenesSweeps A m n).2.2 = true) :
    ∀ p q, p < n → q < n → p ≠ q →
      ∑ r ∈ range m, (hestenesSweeps A m n).1.get r p * (hestenesSweeps A m n).1.get r q = 0 := by
  revert hstop
  unfold hestenesSweeps
  apply foldl_inv (fun st : Mat ℝ × Mat ℝ × Bool => st.2.2 = true → ∀ p q, p < n → q < n → p ≠ q →
      ∑ r ∈ range m, st.1.get r p * st.1.get r q = 0)
  · intro st _ h
    split_ifs with hs
    · exact h
    · intro hflag p q hp hq hpq
      simp only [Bool.not_eq_true'] at hflag
      obtain ⟨h1, h2⟩ := hestenes_fold_still (m := m) (n := n) (sweepPairs n) st.1 st.2.1 hflag
      simp only [h1]
      rcases lt_or_gt_of_ne hpq with hlt | hlt
      · rw [← colDot_eq]; exact h2 _ (pair_mem_sweepPairs hlt hq)
      · rw [Finset.sum_congr rfl (fun r _ => mul_comm _ _), ← colDot_eq]; exact h2 _ (pair_mem_sweepPairs hlt hp)
  · simp

/-! ## Two-sided Jacobi (`eigh`) -/

/-- The rotated entry in column `p` of row `r` (and row `p` of column `r`). -/
noncomputable def gpf (a : Mat ℝ) (p q : Nat) (sn tau : ℝ) (r : Nat) : ℝ := a.get r p - sn * (a.get r q + a.get r p * tau)
/-- The rotated entry in column `q` of row `r` (and row `q` of column `r`). -/
noncomputable def hqf (a : Mat ℝ) (p q : Nat) (sn tau : ℝ) (r : Nat) : ℝ := a.get r q + sn * (a.get r p - a.get r q * tau)

theorem wf_eighRotRow {a : Mat ℝ} {n : Nat} (ha : WF a n n) (p q : Nat) (sn tau : ℝ) (r : Nat) :
    WF (eighRotRow p q sn tau a r) n n := by
  unfold eighRotRow; split_ifs
  · exact wf_set (wf_set (wf_set (wf_set ha _ _ _) _ _ _) _ _ _) _ _ _
  · exact ha

theorem get_eighRotRow {a : Mat ℝ} {n p q : Nat} (ha : WF a n n) (hp : p < n) (hq : q < n) (hpq : p ≠ q)
    (sn tau : ℝ) {r : Nat} (hr : r < n) (i j : Nat) :
    (eighRotRow p q sn tau a r).get i j =
      if r ≠ p ∧ r ≠ q ∧ ((i = r ∧ j = p) ∨ (i = p ∧ j = r)) then gpf a p q sn tau r
      else if r ≠ p ∧ r ≠ q ∧ ((i = r ∧ j = q) ∨ (i = q ∧ j = r)) then hqf a p q sn tau r
      else a.get i j := by
  unfold eighRotRow
  by_cases hr' : r ≠ p ∧ r ≠ q
  · have hb : (r != p && r != q) = true := by simp [hr'.1, hr'.2]
    rw [if_pos hb]
    dsimp only
    have w1 := wf_set ha r p (gpf a p q sn tau r)
    have w2 := wf_set w1 p r (gpf a p q sn tau r)
    have w3 := wf_set w2 r q (hqf a p q sn tau r)
    change ((((a.set r p (gpf a p q sn tau r)).set p r (gpf a p q sn tau r)).set r q (hqf a p q sn tau r)).set
      q r (hqf a p q sn tau r)).get i j = _
    rw [get_set _ w3 hq hr, get_set _ w2 hr hq, get_set _ w1 hp hr, get_set _ ha hr hp]
    have := hr'.1; have := hr'.2
    split_ifs <;> first | rfl | omega
  · have hb : (r != p && r != q) = false := by
      simp only [not_and_or, not_not] at hr'; rcases hr' with h | h <;> simp [h]
    rw [if_neg (by simp [hb]), if_neg (by tauto), if_neg (by tauto)]

theorem get_eighRotRow_fold {n p q : Nat} (hp : p < n) (hq : q < n) (hpq : p ≠ q) (sn tau : ℝ) :
    ∀ (L : List Nat) (a : Mat ℝ), WF a n n → (∀ r ∈ L, r < n) → L.Nodup → ∀ i j,
      (L.foldl (eighRotRow p q sn tau) a).get i j =
        if j = p ∧ i ∈ L ∧ i ≠ p ∧ i ≠ q then gpf a p q sn tau i
        else if i = p ∧ j ∈ L ∧ j ≠ p ∧ j ≠ q then gpf a p q sn tau j
        else if j = q ∧ i ∈ L ∧ i ≠ p ∧ i ≠ q then hqf a p q sn tau i
        else if i = q ∧ j ∈ L ∧ j ≠ p ∧ j ≠ q then hqf a p q sn tau j
        else a.get i j
  | [], a, _, _, _, i, j => by simp
  | x :: L, a, ha, hL, hN, i, j => by
    have hx := hL x (by simp)
    have hxL := (List.nodup_cons.1 hN).1
    rw [List.foldl_cons, get_eighRotRow_fold hp hq hpq sn tau L _ (wf_eighRotRow ha _ _ _ _ _)
      (fun r h => hL r (by simp [h])) (List.nodup_cons.1 hN).2]
    have hg : ∀ r, r ∈ L → r ≠ p → r ≠ q →
        gpf (eighRotRow p q sn tau a x) p q sn tau r = gpf a p q sn tau r ∧
        hqf (eighRotRow p q sn tau a x) p q sn tau r = hqf a p q sn tau r := by
      intro r hr hrp hrq
      have hrx : r ≠ x := fun e => hxL (e ▸ hr)
      simp only [gpf, hqf, get_eighRotRow ha hp hq hpq sn tau hx]
      constructor <;> (split_ifs <;> first | rfl | omega)
    have e := get_eighRotRow ha hp hq hpq sn tau hx i j
    by_cases c1 : j = p ∧ i ∈ L ∧ i ≠ p ∧ i ≠ q
    · rw [if_pos c1, (hg i c1.2.1 c1.2.2.1 c1.2.2.2).1, if_pos ⟨c1.1, by simp [c1.2.1], c1.2.2⟩]
    by_cases c2 : i = p ∧ j ∈ L ∧ j ≠ p ∧ j ≠ q
    · rw [if_neg c1, if_pos c2, (hg j c2.2.1 c2.2.2.1 c2.2.2.2).1, if_neg (by simp; omega),
        if_pos ⟨c2.1, by simp [c2.2.1], c2.2.2⟩]
    by_cases c3 : j = q ∧ i ∈ L ∧ i ≠ p ∧ i ≠ q
    · rw [if_neg c1, if_neg c2, if_pos c3, (hg i c3.2.1 c3.2.2.1 c3.2.2.2).2, if_neg (by simp; omega),
        if_neg (by simp; omega), if_pos ⟨c3.1, by simp [c3.2.1], c3.2.2⟩]
    by_cases c4 : i = q ∧ j ∈ L ∧ j ≠ p ∧ j ≠ q
    · rw [if_neg c1, if_neg c2, if_neg c3, if_pos c4, (hg j c4.2.1 c4.2.2.1 c4.2.2.2).2, if_neg (by simp; omega),
        if_neg (by simp; omega), if_neg (by simp; omega), if_pos ⟨c4.1, by simp [c4.2.1], c4.2.2⟩]
    rw [if_neg c1, if_neg c2, if_neg c3, if_neg c4, e]
    simp only [List.mem_cons]
    by_cases d1 : x ≠ p ∧ x ≠ q ∧ (i = x ∧ j = p ∨ i = p ∧ j = x)
    · rw [if_pos d1]
      obtain ⟨hxp, hxq, ⟨rfl, rfl⟩ | ⟨rfl, rfl⟩⟩ := d1
      · rw [if_pos ⟨rfl, Or.inl rfl, hxp, hxq⟩]
      · rw [if_neg (by rintro ⟨h, -⟩; omega), if_pos ⟨rfl, Or.inl rfl, hxp, hxq⟩]
    rw [if_neg d1]
    by_cases d2 : x ≠ p ∧ x ≠ q ∧ (i = x ∧ j = q ∨ i = q ∧ j = x)
    · rw [if_pos d2]
      obtain ⟨hxp, hxq, ⟨rfl, rfl⟩ | ⟨rfl, rfl⟩⟩ := d2
      · rw [if_neg (by rintro ⟨h, -⟩; omega), if_neg (by rintro ⟨h, -⟩; omega), if_pos ⟨rfl, Or.inl rfl, hxp, hxq⟩]
      · rw [if_neg (by rintro ⟨h, -⟩; omega), if_neg (by rintro ⟨h, -⟩; omega), if_neg (by rintro ⟨h, -⟩; omega),
          if_pos ⟨rfl, Or.inl rfl, hxp, hxq⟩]
    rw [if_neg d2]
    rw [if_neg, if_neg, if_neg, if_neg]
    · rintro ⟨h1, h2 | h2, h3, h4⟩
      · exact d2 ⟨h2 ▸ h3, h2 ▸ h4, Or.inr ⟨h1, h2⟩⟩
      · exact c4 ⟨h1, h2, h3, h4⟩
    · rintro ⟨h1, h2 | h2, h3, h4⟩
      · exact d2 ⟨h2 ▸ h3, h2 ▸ h4, Or.inl ⟨h2, h1⟩⟩
      · exact c3 ⟨h1, h2, h3, h4⟩
    · rintro ⟨h1, h2 | h2, h3, h4⟩
      · exact d1 ⟨h2 ▸ h3, h2 ▸ h4, Or.inr ⟨h1, h2⟩⟩
      · exact c2 ⟨h1, h2, h3, h4⟩
    · rintro ⟨h1, h2 | h2, h3, h4⟩
      · exact d1 ⟨h2 ▸ h3, h2 ▸ h4, Or.inl ⟨h2, h1⟩⟩
      · exact c1 ⟨h1, h2, h3, h4⟩

/-- The `eigh` rotation, given the algebraic facts about its angle, is `Jᵀ·A·J`. -/
theorem eigh_rot_toM {a : Mat ℝ} {n p q : Nat} (ha : WF a n n)
    (hsym : ∀ i j, i < n → j < n → a.get i j = a.get j i) (hp : p < n) (hq : q < n) (hpq : p ≠ q)
    {t c sn tau : ℝ} (H1 : 1 - sn * tau = c)
    (Hpp : c * c * a.get p p - 2 * c * sn * a.get p q + sn * sn * a.get q q = a.get p p - t * a.get p q)
    (Hqq : sn * sn * a.get p p + 2 * c * sn * a.get p q + c * c * a.get q q = a.get q q + t * a.get p q)
    (Hpq : c * sn * (a.get p p - a.get q q) + (c * c - sn * sn) * a.get p q = 0) :
    toM ((List.range n).foldl (eighRotRow p q sn tau)
        ((((a.set p p (a.get p p - t * a.get p q)).set q q (a.get q q + t * a.get p q)).set p q 0).set q p 0)) n n =
      (Jm n p q c sn)ᵀ * toM a n n * Jm n p q c sn := by
  set a1 := (((a.set p p (a.get p p - t * a.get p q)).set q q (a.get q q + t * a.get p q)).set p q 0).set q p 0
    with ha1def
  have w1 : WF a1 n n := wf_set (wf_set (wf_set (wf_set ha _ _ _) _ _ _) _ _ _) _ _ _
  have g1 : ∀ i j, a1.get i j = if i = q ∧ j = p then 0 else if i = p ∧ j = q then 0
      else if i = q ∧ j = q then a.get q q + t * a.get p q else if i = p ∧ j = p then a.get p p - t * a.get p q
      else a.get i j := by
    intro i j
    rw [ha1def, get_set _ (wf_set (wf_set (wf_set ha _ _ _) _ _ _) _ _ _) hq hp,
      get_set _ (wf_set (wf_set ha _ _ _) _ _ _) hp hq, get_set _ (wf_set ha _ _ _) hq hq, get_set _ ha hp hp]
  have gp1 : ∀ r, r ≠ p → r ≠ q → gpf a1 p q sn tau r = gpf a p q sn tau r ∧ hqf a1 p q sn tau r = hqf a p q sn tau r := by
    intro r hrp hrq; simp only [gpf, hqf, g1]; simp [hrp, hrq]
  have Hc : c * a.get p p - sn * a.get p q = c * a.get p p - sn * a.get p q := rfl
  ext i j
  rw [mul_Jm hp hq hpq, Jt_mul hp hq hpq, Jt_mul hp hq hpq, Jt_mul hp hq hpq]
  simp only [toM, Matrix.of_apply]
  rw [get_eighRotRow_fold hp hq hpq sn tau _ a1 w1 (fun r h => by simpa using h) List.nodup_range]
  have hi := i.2; have hj := j.2
  have s1 := hsym p q hp hq
  by_cases hip : (i : Nat) = p
  · by_cases hjp : (j : Nat) = p
    · simp [hip, hjp, hpq, Ne.symm hpq, g1]; linear_combination -Hpp + 0 * s1 - c * sn * s1
    by_cases hjq : (j : Nat) = q
    · simp [hip, hjp, hjq, hpq, Ne.symm hpq, g1]; linear_combination -Hpq - sn * sn * s1
    · have := gp1 j hjp hjq
      simp [hip, hjp, hjq, hpq, Ne.symm hpq, this.1, this.2]; simp only [gpf, hqf, hsym p j hp hj, hsym q j hq hj]; linear_combination (a.get j p) * H1
  by_cases hiq : (i : Nat) = q
  · by_cases hjp : (j : Nat) = p
    · simp [hiq, hjp, hpq, Ne.symm hpq, g1]; linear_combination -Hpq + c * c * s1
    by_cases hjq : (j : Nat) = q
    · simp [hiq, hjp, hjq, hpq, Ne.symm hpq, g1]; linear_combination -Hqq + c * sn * s1
    · have := gp1 j hjp hjq
      simp [hiq, hjp, hjq, hpq, Ne.symm hpq, this.1, this.2]; simp only [gpf, hqf, hsym p j hp hj, hsym q j hq hj]; linear_combination (a.get j q) * H1
  · by_cases hjp : (j : Nat) = p
    · have := gp1 i hip hiq
      simp [hip, hiq, hjp, hpq, Ne.symm hpq, this.1, this.2]; simp only [gpf, hqf]; linear_combination (a.get i p) * H1
    by_cases hjq : (j : Nat) = q
    · have := gp1 i hip hiq
      simp [hip, hiq, hjp, hjq, hpq, Ne.symm hpq, this.1, this.2]; simp only [gpf, hqf]; linear_combination (a.get i q) * H1
    · simp [hip, hiq, hjp, hjq, g1]

/-! ## The `eigh` angle -/

theorem eigh_t (θ : ℝ) :
    let t0 := 1 / (|θ| + Real.sqrt (θ * θ + 1))
    let t := if θ < 0 then -t0 else t0
    t * t + 2 * θ * t - 1 = 0 := by
  intro t0 t
  have hr : Real.sqrt (θ * θ + 1) ^ 2 = θ * θ + 1 := Real.sq_sqrt (by nlinarith [mul_self_nonneg θ])
  have hr0 : 0 ≤ Real.sqrt (θ * θ + 1) := Real.sqrt_nonneg _
  have hu : |θ| ^ 2 = θ * θ := by rw [sq_abs]; ring
  have hD : 0 < |θ| + Real.sqrt (θ * θ + 1) := by
    have : 0 < Real.sqrt (θ * θ + 1) := Real.sqrt_pos.2 (by nlinarith [mul_self_nonneg θ])
    linarith [abs_nonneg θ]
  have key : t0 * t0 + 2 * |θ| * t0 - 1 = 0 := by
    have hr' : Real.sqrt (θ ^ 2 + 1) ^ 2 = θ ^ 2 + 1 := Real.sq_sqrt (by positivity)
    have hu' : |θ| ^ 2 = θ ^ 2 := sq_abs θ
    simp only [t0]; field_simp; linear_combination hu' - hr'
  simp only [t]
  split_ifs with h
  · rw [abs_of_neg h] at key; linarith [key]
  · rw [abs_of_nonneg (not_lt.1 h)] at key; exact key

theorem eigh_rot_facts {app aqq apq t : ℝ} (F : apq * (t * t - 1) + t * (aqq - app) = 0) :
    let c := 1 / Real.sqrt (t * t + 1)
    let sn := t * c
    let tau := sn / (1 + c)
    1 - sn * tau = c ∧
      c * c * app - 2 * c * sn * apq + sn * sn * aqq = app - t * apq ∧
      sn * sn * app + 2 * c * sn * apq + c * c * aqq = aqq + t * apq ∧
      c * sn * (app - aqq) + (c * c - sn * sn) * apq = 0 := by
  intro c sn tau
  have h0 : 0 < t * t + 1 := by nlinarith [mul_self_nonneg t]
  have hs := Real.sqrt_pos.2 h0
  have hs2 : Real.sqrt (t * t + 1) ^ 2 = t * t + 1 := Real.sq_sqrt h0.le
  have hc : 0 < c := by simp only [c]; positivity
  have F2 : c * c * (t * t + 1) = 1 := by
    have hs2' : Real.sqrt (t ^ 2 + 1) ^ 2 = t ^ 2 + 1 := Real.sq_sqrt (by positivity)
    simp only [c]; field_simp; linarith
  refine ⟨?_, ?_, ?_, ?_⟩
  · simp only [tau, sn]
    have : 1 + c ≠ 0 := by linarith
    field_simp
    linear_combination (-1 : ℝ) * F2
  · simp only [sn]; linear_combination (app - t * apq) * F2 + c ^ 2 * t * F
  · simp only [sn]; linear_combination (aqq + t * apq) * F2 - c ^ 2 * t * F
  · simp only [sn]; linear_combination (-c ^ 2) * F

/-! ## `eigh`'s invariant -/

/-- What `eigh` keeps: `Vᵀ·S·V = A` with `V` orthogonal. -/
structure EInv (S : Mat ℝ) (n : Nat) (st : Mat ℝ × Mat ℝ × Bool) : Prop where
  wfa : WF st.1 n n
  wfv : WF st.2.1 n n
  eq : (toM st.2.1 n n)ᵀ * toM S n n * toM st.2.1 n n = toM st.1 n n
  orth : (toM st.2.1 n n)ᵀ * toM st.2.1 n n = 1

theorem EInv.symm {S : Mat ℝ} {n : Nat} {st : Mat ℝ × Mat ℝ × Bool} (h : EInv S n st)
    (hS : (toM S n n)ᵀ = toM S n n) : ∀ i j, i < n → j < n → st.1.get i j = st.1.get j i := by
  intro i j hi hj
  have : (toM st.1 n n)ᵀ = toM st.1 n n := by
    rw [← h.eq, Matrix.transpose_mul, Matrix.transpose_mul, Matrix.transpose_transpose, hS, Matrix.mul_assoc]
  have := congrFun (congrFun this ⟨j, hj⟩) ⟨i, hi⟩
  simpa [toM, Matrix.transpose_apply] using this

theorem eighRotV_eq (p q : Nat) (sn tau : ℝ) : eighRotV p q sn tau = rotCols p q (1 - sn * tau) sn := by
  funext v r
  simp only [eighRotV, rotCols]
  congr 1
  · congr 1; ring
  · ring

theorem wf_eighRotRow_fold {a : Mat ℝ} {n p q : Nat} {sn tau : ℝ} (ha : WF a n n) :
    WF ((List.range n).foldl (eighRotRow p q sn tau) a) n n :=
  wf_foldl _ (fun b r h => wf_eighRotRow h p q sn tau r) _ a ha

theorem eigh_rot_inv {S a v : Mat ℝ} {n p q : Nat} {b : Bool} (hS : (toM S n n)ᵀ = toM S n n)
    (h : EInv S n (a, v, b)) (hpq : p < q ∧ q < n) (t : ℝ)
    (F : a.get p q * (t * t - 1) + t * (a.get q q - a.get p p) = 0) :
    EInv S n ((List.range n).foldl (eighRotRow p q (t * (1 / Real.sqrt (t * t + 1)))
        (t * (1 / Real.sqrt (t * t + 1)) / (1 + 1 / Real.sqrt (t * t + 1))))
        ((((a.set p p (a.get p p - t * a.get p q)).set q q (a.get q q + t * a.get p q)).set p q 0).set q p 0),
      (List.range n).foldl (eighRotV p q (t * (1 / Real.sqrt (t * t + 1)))
        (t * (1 / Real.sqrt (t * t + 1)) / (1 + 1 / Real.sqrt (t * t + 1)))) v, true) := by
  obtain ⟨H1, Hpp, Hqq, Hpq⟩ := eigh_rot_facts (app := a.get p p) (aqq := a.get q q) F
  have hsym := h.symm hS
  obtain ⟨wfa, wfv, heq, horth⟩ := h
  simp only at wfa wfv heq horth hsym
  have hp : p < n := by omega
  have hne : p ≠ q := by omega
  have hcs : (1 / Real.sqrt (t * t + 1)) * (1 / Real.sqrt (t * t + 1)) +
      (t * (1 / Real.sqrt (t * t + 1))) * (t * (1 / Real.sqrt (t * t + 1))) = 1 := by
    have := rot_cs t; rw [show 1 + t * t = t * t + 1 by ring] at this; linarith
  rw [eighRotV_eq, H1]
  refine ⟨wf_eighRotRow_fold ?_, wf_rotCols_fold wfv _ _ _ _ _, ?_, ?_⟩
  · exact wf_set (wf_set (wf_set (wf_set wfa _ _ _) _ _ _) _ _ _) _ _ _
  · simp only
    rw [eigh_rot_toM wfa hsym hp hpq.2 hne H1 Hpp Hqq Hpq, toM_rotCols_fold wfv hp hpq.2 hne, ← heq]
    simp only [Matrix.transpose_mul, Matrix.mul_assoc]
  · simp only
    rw [toM_rotCols_fold wfv hp hpq.2 hne, Matrix.transpose_mul, Matrix.mul_assoc, ← Matrix.mul_assoc _ (toM _ n n),
      horth, Matrix.one_mul, Jm_orth hp hpq.2 hne hcs]

theorem eighStep_inv {S : Mat ℝ} {n : Nat} (hS : (toM S n n)ᵀ = toM S n n) {st : Mat ℝ × Mat ℝ × Bool}
    (h : EInv S n st) {pq : Nat × Nat} (hpq : pq.1 < pq.2 ∧ pq.2 < n) : EInv S n (eighStep n st pq) := by
  obtain ⟨a, v, b⟩ := st
  obtain ⟨p, q⟩ := pq
  simp only at hpq
  have hp : p < n := by omega
  have hne : p ≠ q := by omega
  have hqq : (a.set p p (a.get p p - (0 : ℝ))).get q q = a.get q q := by
    rw [get_set _ h.wfa hp hp]; simp [Ne.symm hne]
  unfold eighStep
  dsimp only
  split_ifs with h0 h1 h2
  · exact h
  · exfalso
    simp only [r_isZero, decide_eq_true_eq] at h0
    simp only [j_le, j_abs, j_tolEigh, zero_mul, Bool.and_eq_true, decide_eq_true_eq] at h1
    exact h0 (abs_nonpos_iff.1 h1.1)
  all_goals
    simp only [r_isZero, decide_eq_true_eq] at h0
    have hget : ∀ (x : ℝ), (a.set p p x).get q q = a.get q q := by
      intro x; rw [get_set _ h.wfa hp hp]; simp [Ne.symm hne]
    simp only [hget, r_zero, r_one, r_sqrt, j_abs, j_lt, decide_eq_true_eq] at *
    refine eigh_rot_inv hS h ⟨hpq.1, hpq.2⟩ _ ?_
    have ht := eigh_t ((a.get q q - a.get p p) / ((1 + 1) * a.get p q))
    simp only at ht
    set θ := (a.get q q - a.get p p) / ((1 + 1) * a.get p q) with hθ
    have hθ' : a.get q q - a.get p p = 2 * a.get p q * θ := by rw [hθ]; field_simp; ring
    split_ifs at ht <;> first | (rw [hθ']; linear_combination a.get p q * ht) | (exfalso; simp_all) | skip

/-- **`eigh`'s invariant**: after any number of sweeps, `Vᵀ·S·V = A` with `Vᵀ·V = I`. -/
theorem eighSweeps_inv {S : Mat ℝ} {n : Nat} (hS0 : WF S n n) (hS : (toM S n n)ᵀ = toM S n n) :
    EInv S n (eighSweeps S n) := by
  unfold eighSweeps
  apply foldl_inv
  · intro st _ h
    split_ifs
    · exact h
    · have := foldl_inv_mem (EInv S n) (eighStep n) (sweepPairs n)
        (fun st pq hm h => eighStep_inv hS h (mem_sweepPairs hm)) (st.1, st.2.1, false)
        ⟨h.wfa, h.wfv, h.eq, h.orth⟩
      exact ⟨this.wfa, this.wfv, this.eq, this.orth⟩
  · exact ⟨hS0, wf_eye n, by rw [toM_eye, Matrix.transpose_one, Matrix.one_mul, Matrix.mul_one],
      by rw [toM_eye, Matrix.transpose_one, Matrix.mul_one]⟩

theorem eighStep_flag {n : Nat} {st : Mat ℝ × Mat ℝ × Bool} (h : st.2.2 = true) (pq : Nat × Nat) :
    (eighStep n st pq).2.2 = true := by
  unfold eighStep; dsimp only; split_ifs <;> simp [h]

theorem eigh_fold_flag {n : Nat} (L : List (Nat × Nat)) (st : Mat ℝ × Mat ℝ × Bool) (h : st.2.2 = true) :
    (L.foldl (eighStep n) st).2.2 = true :=
  foldl_inv (fun st : Mat ℝ × Mat ℝ × Bool => st.2.2 = true) _ (fun s x h => eighStep_flag h x) L st h

theorem eigh_fold_still {n : Nat} :
    ∀ (L : List (Nat × Nat)) (a v : Mat ℝ), (L.foldl (eighStep n) (a, v, false)).2.2 = false →
      L.foldl (eighStep n) (a, v, false) = (a, v, false) ∧ ∀ pq ∈ L, a.get pq.1 pq.2 = 0
  | [], _, _, _ => by simp
  | x :: L, a, v, h => by
    rw [List.foldl_cons] at h ⊢
    have key : (eighStep n (a, v, false) x = (a, v, false) ∧ a.get x.1 x.2 = 0) ∨
        (eighStep n (a, v, false) x).2.2 = true := by
      unfold eighStep; dsimp only
      split_ifs with h0 h1
      · left; exact ⟨rfl, by simpa using h0⟩
      · exfalso
        simp only [r_isZero, decide_eq_true_eq] at h0
        simp only [j_le, j_abs, j_tolEigh, zero_mul, Bool.and_eq_true, decide_eq_true_eq] at h1
        exact h0 (abs_nonpos_iff.1 h1.1)
      all_goals right; rfl
    have hx : eighStep n (a, v, false) x = (a, v, false) ∧ a.get x.1 x.2 = 0 := by
      rcases key with k | k
      · exact k
      · have := eigh_fold_flag (n := n) L _ k; rw [this] at h; exact absurd h (by simp)
    rw [hx.1] at h ⊢
    obtain ⟨h1, h2⟩ := eigh_fold_still L a v h
    refine ⟨h1, ?_⟩
    intro pq hpq; simp at hpq; rcases hpq with rfl | hpq
    · exact hx.2
    · exact h2 pq hpq

theorem eighSweeps_still (S : Mat ℝ) (n : Nat) (hstop : (eighSweeps S n).2.2 = true) :
    ∀ p q, p < q → q < n → (eighSweeps S n).1.get p q = 0 := by
  revert hstop
  unfold eighSweeps
  apply foldl_inv (fun st : Mat ℝ × Mat ℝ × Bool => st.2.2 = true → ∀ p q, p < q → q < n → st.1.get p q = 0)
  · intro st _ h
    split_ifs with hs
    · exact h
    · intro hflag p q hpq hq
      simp only [Bool.not_eq_true'] at hflag
      obtain ⟨h1, h2⟩ := eigh_fold_still (n := n) (sweepPairs n) st.1 st.2.1 hflag
      simp only [h1]
      exact h2 _ (pair_mem_sweepPairs hpq hq)
  · simp

/-- **`eigh` at convergence**: if the loop stopped because a sweep rotated
nothing, `Vᵀ·S·V` is diagonal, so `S = V·D·Vᵀ` with `V` orthogonal and `D`
the diagonal the model returns as eigenvalues. -/
theorem eighSweeps_diag {S : Mat ℝ} {n : Nat} (hS0 : WF S n n) (hS : (toM S n n)ᵀ = toM S n n)
    (hstop : (eighSweeps S n).2.2 = true) :
    (toM (eighSweeps S n).2.1 n n)ᵀ * toM S n n * toM (eighSweeps S n).2.1 n n =
      Matrix.diagonal (fun i : Fin n => (eighSweeps S n).1.get i i) := by
  have h := eighSweeps_inv hS0 hS
  rw [h.eq]
  ext i j
  simp only [toM, Matrix.of_apply, Matrix.diagonal_apply]
  split_ifs with hij
  · rw [hij]
  · have hne : (i : Nat) ≠ j := fun e => hij (Fin.ext e)
    rcases lt_or_gt_of_ne hne with hlt | hlt
    · exact eighSweeps_still S n hstop _ _ hlt j.2
    · rw [h.symm hS _ _ i.2 j.2]; exact eighSweeps_still S n hstop _ _ hlt i.2

/-- And then `S = V·D·Vᵀ`. -/
theorem eighSweeps_spectral {S : Mat ℝ} {n : Nat} (hS0 : WF S n n) (hS : (toM S n n)ᵀ = toM S n n)
    (hstop : (eighSweeps S n).2.2 = true) :
    toM S n n = toM (eighSweeps S n).2.1 n n * Matrix.diagonal (fun i : Fin n => (eighSweeps S n).1.get i i) *
      (toM (eighSweeps S n).2.1 n n)ᵀ := by
  have h := eighSweeps_inv hS0 hS
  have hV : toM (eighSweeps S n).2.1 n n * (toM (eighSweeps S n).2.1 n n)ᵀ = 1 :=
    mul_eq_one_comm.1 h.orth
  rw [← eighSweeps_diag hS0 hS hstop, ← Matrix.mul_assoc, ← Matrix.mul_assoc, hV, Matrix.one_mul,
    Matrix.mul_assoc, hV, Matrix.mul_one]

/-- `svd`: `A = G·Vᵀ`, with `V` orthogonal. -/
theorem hestenesSweeps_factor {A : Mat ℝ} {m n : Nat} (hA : WF A m n) :
    toM A m n = toM (hestenesSweeps A m n).1 m n * (toM (hestenesSweeps A m n).2.1 n n)ᵀ := by
  have h := hestenesSweeps_inv hA
  have hV : toM (hestenesSweeps A m n).2.1 n n * (toM (hestenesSweeps A m n).2.1 n n)ᵀ = 1 :=
    mul_eq_one_comm.1 h.orth
  rw [h.eq, Matrix.mul_assoc, hV, Matrix.mul_one]
