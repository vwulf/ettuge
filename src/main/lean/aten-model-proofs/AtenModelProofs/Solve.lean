import AtenModelProofs.Det

/-!
# Solves and inverses

`trsm`'s loop is a fold of `triStep`; forward and back substitution solve their
triangular systems (`triSolveVec_lower`, `triSolveVec_upper`). With `P·L·U = A`
from `LU.lean`, `getrs` solves `A·X = B` for every invertible `A`
(`luSolve_mul`). `luFactor`'s `info` is zero exactly when `U`'s diagonal has no
zero, that is when `det A ≠ 0`, so `inv` returns the two-sided inverse or `none`
exactly for singular `A` (`invMat_mul`, `invMat_eq_none_iff`).
-/

namespace AtenModel.Linalg.Proofs
variable {α : Type} [Fieldish α]

/-- One column of `trsm`'s loop: scale `x[k]`, then eliminate it from the later equations. -/
def triStep (t : Mat α) (n : Nat) (lower unit : Bool) (x : Array α) (k : Nat) : Array α :=
  let x := if unit then x else x.set! k (x[k]! / t.get k k)
  (if lower then List.range' (k + 1) (n - (k + 1)) else List.range k).foldl
    (fun x i => x.set! i (x[i]! - x[k]! * t.get i k)) x

theorem triSolveVec_eq (t : Mat α) (n : Nat) (lower unit : Bool) (b : Array α) :
    triSolveVec t n lower unit b =
      (if lower then List.range n else (List.range n).reverse).foldl (triStep t n lower unit) b := by
  simp only [triSolveVec, Id.run, ite_yield, List.forIn_pure_yield_eq_foldl, bind_pure_comp, map_pure,
    bind_pure]
  congr 2
  funext x k
  simp only [triStep]
  cases unit <;> rfl

/-- The inner loop of `trsm`: subtract `x[k]·t[i, k]` from each later equation `i`. -/
theorem getElem!_elimVec (t : Mat α) (k : Nat) :
    ∀ (L : List Nat) (x : Array α), k ∉ L → L.Nodup → (∀ i ∈ L, i < x.size) → ∀ j,
      (L.foldl (fun x i => x.set! i (x[i]! - x[k]! * t.get i k)) x)[j]! =
        if j ∈ L then x[j]! - x[k]! * t.get j k else x[j]!
  | [], _, _, _, _, _ => by simp
  | y :: ys, x, hk, hN, hL, j => by
    have hy := hL y (by simp)
    have hky : k ≠ y := fun h => hk (by simp [h])
    rw [List.foldl_cons, getElem!_elimVec t k ys _ (fun h => hk (by simp [h])) (List.nodup_cons.1 hN).2
      (fun i h => by simp [Array.set!_eq_setIfInBounds]; exact hL i (by simp [h]))]
    have hyys := (List.nodup_cons.1 hN).1
    simp only [Array.set!_eq_setIfInBounds, getElem!_def, Array.getElem?_setIfInBounds, hy, if_true]
    by_cases h1 : j = y
    · subst h1; simp [hyys]
    · simp [Ne.symm h1, h1, Ne.symm hky]

theorem size_triStep (t : Mat α) (n : Nat) (lower unit : Bool) (x : Array α) (k : Nat) :
    (triStep t n lower unit x k).size = x.size := by
  unfold triStep
  have : ∀ (L : List Nat) (x : Array α), (L.foldl (fun x i => x.set! i (x[i]! - x[k]! * t.get i k)) x).size = x.size := by
    intro L; induction L with
    | nil => intro x; rfl
    | cons y ys ih => intro x; rw [List.foldl_cons, ih]; simp [Array.set!_eq_setIfInBounds]
  rw [this]; split <;> simp [Array.set!_eq_setIfInBounds]

/-- The rows below (or above) `k` that step `k` updates. -/
def rest (n : Nat) (lower : Bool) (k : Nat) : List Nat :=
  if lower then List.range' (k + 1) (n - (k + 1)) else List.range k

theorem mem_rest {n k j : Nat} {lower : Bool} :
    j ∈ rest n lower k ↔ (if lower then k < j ∧ j < n else j < k) := by
  unfold rest; cases lower <;> simp [List.mem_range'_1] <;> omega

theorem getElem!_triStep (t : Mat α) {n : Nat} (lower unit : Bool) (x : Array α) {k : Nat} (hx : x.size = n)
    (hk : k < n) (j : Nat) :
    (triStep t n lower unit x k)[j]! =
      let xk := if unit then x[k]! else x[k]! / t.get k k
      if j = k then xk else if j ∈ rest n lower k then x[j]! - xk * t.get j k else x[j]! := by
  unfold triStep
  set x1 := (if unit then x else x.set! k (x[k]! / t.get k k)) with hx1
  have hs1 : x1.size = n := by rw [hx1]; split <;> simp [Array.set!_eq_setIfInBounds, hx]
  have hk1 : x1[k]! = if unit then x[k]! else x[k]! / t.get k k := by
    rw [hx1]; split
    · rfl
    · simp [Array.set!_eq_setIfInBounds, getElem!_def, Array.getElem?_setIfInBounds, hx, hk]
  have hj1 : ∀ j, j ≠ k → x1[j]! = x[j]! := by
    intro j hj; rw [hx1]; split
    · rfl
    · simp [Array.set!_eq_setIfInBounds, getElem!_def, Array.getElem?_setIfInBounds, Ne.symm hj]
  have hkr : k ∉ rest n lower k := by rw [mem_rest]; split <;> omega
  have hrn : ∀ i ∈ rest n lower k, i < x1.size := by
    intro i hi; rw [mem_rest] at hi; rw [hs1]; split at hi <;> omega
  have hnd : (rest n lower k).Nodup := by unfold rest; split <;> [exact List.nodup_range'; exact List.nodup_range]
  rw [show (if lower = true then List.range' (k + 1) (n - (k + 1)) else List.range k) = rest n lower k from rfl,
    getElem!_elimVec t k _ x1 hkr hnd hrn j, hk1]
  simp only
  by_cases hjk : j = k
  · subst hjk; simp [hkr, hk1]
  · simp only [hjk, if_false, hj1 j hjk]

/-! ## Triangular solves solve -/

section Field
open Finset
variable {F : Type} [Field F] [DecidableEq F] [PivotOrder F]

/-- The coefficient `trsm` reads: the lower (or upper) triangle of `t`, with a
unit diagonal if `unit`, and zero elsewhere. -/
def Tc (t : Mat F) (lower unit : Bool) (i j : Nat) : F :=
  if (if lower then j < i else i < j) then t.get i j else if i = j then (if unit then 1 else t.get i i) else 0

theorem tc_diag (t : Mat F) (lower unit : Bool) (k : Nat) :
    Tc t lower unit k k * (if unit then 1 else 1 / t.get k k) = (if unit then 1 else t.get k k / t.get k k) := by
  unfold Tc; cases lower <;> cases unit <;> simp [div_eq_mul_inv]

/-- Forward substitution: after `K` steps the first `K` equations hold and the
rest have had the first `K` unknowns moved to the right. -/
theorem triSolveVec_lower (t : Mat F) (n : Nat) (unit : Bool) (b : Array F) (hb : b.size = n)
    (hd : unit = false → ∀ k < n, t.get k k ≠ 0) :
    let x := triSolveVec t n true unit b
    x.size = n ∧ ∀ i < n, ∑ j ∈ range n, Tc t true unit i j * x[j]! = b[i]! := by
  have key : ∀ K ≤ n, let x := (List.range K).foldl (triStep t n true unit) b
      x.size = n ∧ (∀ i < K, ∑ j ∈ range n, Tc t true unit i j * x[j]! = b[i]!) ∧
        (∀ i, K ≤ i → i < n → x[i]! + ∑ j ∈ range K, Tc t true unit i j * x[j]! = b[i]!) := by
    intro K
    induction K with
    | zero => intro _; simp [hb]
    | succ K ih =>
      intro hK
      obtain ⟨hs, ha, hbb⟩ := ih (by omega)
      rw [List.range_succ, List.foldl_append, List.foldl_cons, List.foldl_nil]
      set x := (List.range K).foldl (triStep t n true unit) b
      have hK' : K < n := by omega
      have hx := getElem!_triStep t true unit x hs hK'
      set xk := if unit then x[K]! else x[K]! / t.get K K with hxk
      have hTk : Tc t true unit K K * xk = x[K]! := by
        unfold Tc; simp only [lt_irrefl, if_false, if_true, hxk]
        cases unit
        · simp; field_simp [hd rfl K hK']
        · simp
      have hyj : ∀ j, j < K → (triStep t n true unit x K)[j]! = x[j]! := by
        intro j hj; rw [hx]; simp only [show j ≠ K by omega, if_false, mem_rest]; simp; omega
      have hyK : (triStep t n true unit x K)[K]! = xk := by rw [hx]; simp
      have hyi : ∀ i, K < i → i < n → (triStep t n true unit x K)[i]! = x[i]! - xk * t.get i K := by
        intro i h1 h2; rw [hx]; simp only [show i ≠ K by omega, if_false, mem_rest]; simp [h1, h2]
      -- a row's sum only reaches its own column
      have trunc : ∀ i < n, ∀ (y : Array F), ∑ j ∈ range n, Tc t true unit i j * y[j]! =
          ∑ j ∈ range (i + 1), Tc t true unit i j * y[j]! := by
        intro i hi y
        symm; apply Finset.sum_subset
        · intro j hj; simp at hj ⊢; omega
        · intro j _ hj; simp at hj; unfold Tc; simp [show ¬ j < i by omega, show i ≠ j by omega]
      refine ⟨by rw [size_triStep, hs], ?_, ?_⟩
      · intro i hi
        rw [trunc i (by omega)]
        by_cases hiK : i < K
        · rw [← ha i hiK, trunc i (by omega)]
          apply Finset.sum_congr rfl
          intro j hj; simp at hj; rw [hyj j (by omega)]
        · have : i = K := by omega
          subst this
          rw [Finset.sum_range_succ, hyK, hTk, ← hbb i le_rfl hK']
          rw [add_comm]; congr 1
          apply Finset.sum_congr rfl
          intro j hj; simp at hj; rw [hyj j hj]
      · intro i h1 h2
        rw [Finset.sum_range_succ, hyi i (by omega) h2, hyK, ← hbb i (by omega) h2]
        have : Tc t true unit i K = t.get i K := by unfold Tc; simp [show K < i by omega]
        rw [this]
        have e : ∑ j ∈ range K, Tc t true unit i j * (triStep t n true unit x K)[j]! =
            ∑ j ∈ range K, Tc t true unit i j * x[j]! :=
          Finset.sum_congr rfl (fun j hj => by simp at hj; rw [hyj j hj])
        rw [e]; ring
  obtain ⟨hs, ha, _⟩ := key n le_rfl
  rw [triSolveVec_eq]
  exact ⟨hs, ha⟩

/-- Back substitution, from the last row up. -/
theorem triSolveVec_upper (t : Mat F) (n : Nat) (unit : Bool) (b : Array F) (hb : b.size = n)
    (hd : unit = false → ∀ k < n, t.get k k ≠ 0) :
    let x := triSolveVec t n false unit b
    x.size = n ∧ ∀ i < n, ∑ j ∈ range n, Tc t false unit i j * x[j]! = b[i]! := by
  -- `z s`: rows `s … n−1` done
  let z : Nat → Array F := fun s => (List.range' s (n - s)).foldr (fun k x => triStep t n false unit x k) b
  -- a row's sum only reaches columns at or right of it
  have trunc : ∀ i < n, ∀ (y : Array F), ∑ j ∈ range n, Tc t false unit i j * y[j]! =
      ∑ j ∈ Ico i n, Tc t false unit i j * y[j]! := by
    intro i hi y
    symm; apply Finset.sum_subset
    · intro j hj; simp at hj ⊢; omega
    · intro j hj hj'; simp at hj hj'; unfold Tc; simp [show ¬ i < j by omega, show i ≠ j by omega]
  have key : ∀ d ≤ n, let s := n - d
      (z s).size = n ∧ (∀ i, s ≤ i → i < n → ∑ j ∈ range n, Tc t false unit i j * (z s)[j]! = b[i]!) ∧
        (∀ i < s, (z s)[i]! + ∑ j ∈ Ico s n, Tc t false unit i j * (z s)[j]! = b[i]!) := by
    intro d
    induction d with
    | zero => intro _; simp [z, hb]; intro i _ _; omega
    | succ d ih =>
      intro hd'
      obtain ⟨hs, ha, hbb⟩ := ih (by omega)
      set s := n - (d + 1) with hsdef
      have hs1 : n - d = s + 1 := by omega
      rw [hs1] at hs ha hbb
      have hz : z s = triStep t n false unit (z (s + 1)) s := by
        simp only [z]
        rw [show n - s = (n - (s + 1)) + 1 by omega, List.range'_succ]
        rfl
      dsimp only
      rw [hz]
      set x := z (s + 1)
      have hsn : s < n := by omega
      have hx := getElem!_triStep t false unit x hs hsn
      set xk := if unit then x[s]! else x[s]! / t.get s s with hxk
      have hTk : Tc t false unit s s * xk = x[s]! := by
        unfold Tc; simp only [lt_irrefl, if_false, if_true, hxk]
        cases unit
        · simp; field_simp [hd rfl s hsn]
        · simp
      have hyj : ∀ j, s < j → (triStep t n false unit x s)[j]! = x[j]! := by
        intro j hj; rw [hx]; simp only [show j ≠ s by omega, if_false, mem_rest]; simp; omega
      have hyK : (triStep t n false unit x s)[s]! = xk := by rw [hx]; simp
      have hyi : ∀ i, i < s → (triStep t n false unit x s)[i]! = x[i]! - xk * t.get i s := by
        intro i h1; rw [hx]; simp only [show i ≠ s by omega, if_false, mem_rest]; simp [h1]
      have tail : ∀ i, ∑ j ∈ Ico (s + 1) n, Tc t false unit i j * (triStep t n false unit x s)[j]! =
          ∑ j ∈ Ico (s + 1) n, Tc t false unit i j * x[j]! :=
        fun i => Finset.sum_congr rfl (fun j hj => by simp at hj; rw [hyj j (by omega)])
      refine ⟨by rw [size_triStep, hs], ?_, ?_⟩
      · intro i h1 h2
        rw [trunc i h2]
        by_cases his : s < i
        · rw [← ha i (by omega) h2, trunc i h2]
          apply Finset.sum_congr rfl
          intro j hj; simp at hj; rw [hyj j (by omega)]
        · have : i = s := by omega
          subst this
          rw [Finset.sum_eq_sum_Ico_succ_bot hsn, hyK, hTk, tail, hbb s (by omega)]
      · intro i hi
        rw [Finset.sum_eq_sum_Ico_succ_bot hsn, hyK, hyi i hi, tail, ← hbb i (by omega)]
        have : Tc t false unit i s = t.get i s := by unfold Tc; simp [hi]
        rw [this]; ring
  obtain ⟨hs0, ha, _⟩ := key n le_rfl
  have hz0 : triSolveVec t n false unit b = z 0 := by
    rw [triSolveVec_eq]; simp only [Bool.false_eq_true, if_false, List.foldl_reverse, z]
    rw [Nat.sub_zero, ← List.range_eq_range']
  rw [hz0]
  simp only [Nat.sub_self] at ha hs0
  exact ⟨hs0, fun i hi => ha i (Nat.zero_le _) hi⟩

/-! ## `info` records a zero on `U`'s diagonal -/

/-- Step `k` leaves the diagonal above it alone, and puts the pivot at `(k, k)`. -/
theorem diag_step (h : PivotOK (α := F)) {m n k : Nat} (s : Mat F × Array Nat × Nat) (hs : WF s.1 m n)
    (hkm : k < m) (hkn : k < n) {t : Nat} (ht : t ≤ k) :
    (step m n s k).1.get t t = if t = k then s.1.get (pivot s.1 m k) k else s.1.get t t := by
  have hp := pivot_bounds s.1 hkm
  have htm : t < m := by omega
  have htn : t < n := by omega
  simp only [step]
  split
  · rename_i hz
    rw [get_elim _ hs t t htm htn, if_neg (by omega)]
    obtain ⟨hpk, _⟩ := pivot_zero h s.1 m k hz
    split <;> [(subst t; rw [hpk]); rfl]
  · have hw := wf_pivoted hs hp.2 hkm
    rw [get_elim _ (wf_scaleCol hw k _) t t htm htn, if_neg (by omega), get_scaleCol hw hkn _ t t htm,
      if_neg (by omega), get_pivoted hs hp.2 hkm]
    split
    · subst t; simp [swapIdx]
    · rw [swapIdx_low hp.1 (by omega)]

theorem info_steps (h : PivotOK (α := F)) {A : Mat F} {n : Nat} (hA : WF A n n) :
    ∀ k ≤ n, ((steps A n n k).2.2 = 0 ↔ ∀ t < k, (steps A n n k).1.get t t ≠ 0) := by
  intro k
  induction k with
  | zero => intro _; simp [steps]
  | succ k ih =>
    intro hk
    have hw := (inv_steps h hA k (by simp; omega)).wf
    have ih := ih (by omega)
    rw [steps_succ]
    generalize steps A n n k = s at hw ih ⊢
    have hd : ∀ t < k + 1, (step n n s k).1.get t t = if t = k then s.1.get (pivot s.1 n k) k else s.1.get t t :=
      fun t ht => diag_step h s hw (by omega) (by omega) (by omega)
    have hall : (∀ t < k + 1, (step n n s k).1.get t t ≠ 0) ↔
        (∀ t < k, s.1.get t t ≠ 0) ∧ s.1.get (pivot s.1 n k) k ≠ 0 := by
      constructor
      · intro H
        refine ⟨fun t ht => ?_, ?_⟩
        · have := H t (by omega); rwa [hd t (by omega), if_neg (by omega)] at this
        · have := H k (by omega); rwa [hd k (by omega), if_pos rfl] at this
      · rintro ⟨H1, H2⟩ t ht
        rw [hd t ht]; split
        · exact H2
        · exact H1 t (by omega)
    rw [hall]
    simp only [step]
    split
    · rename_i hz
      simp only [f_isZero, decide_eq_true_eq] at hz
      simp only [hz, ne_eq, not_true_eq_false, and_false, iff_false]
      split <;> simp_all
    · rename_i hz
      simp only [f_isZero, decide_eq_true_eq] at hz
      simp only [ih, hz, ne_eq, not_false_eq_true, and_true]

/-! ## Solves through the LU -/

theorem get_triSolve (t : Mat F) (n : Nat) (lower unit : Bool) (b : Mat F) (k : Nat) {i c : Nat}
    (hi : i < n) (hc : c < k) :
    (triSolve t n lower unit b k).get i c = (triSolveVec t n lower unit (b.col n c))[i]! := by
  unfold triSolve Mat.ofCols
  rw [get_build _ _ _ hi (by simpa using hc)]
  simp [Array.getD_eq_getD_getElem?, hc, Array.getElem!_eq_getD]

theorem getElem!_col (b : Mat F) (n c : Nat) {i : Nat} (hi : i < n) : (b.col n c)[i]! = b.get i c := by
  simp [Mat.col, hi]

theorem size_col (b : Mat F) (n c : Nat) : (b.col n c).size = n := by simp [Mat.col]

theorem tc_L (S : Mat F) (i j : Nat) : Tc S true true i j = Lf S i j := by
  unfold Tc Lf; simp only [if_true]; split_ifs <;> first | rfl | omega | simp_all

theorem tc_U (S : Mat F) (i j : Nat) : Tc S false false i j = Uf S i j := by
  unfold Tc Uf; simp only [Bool.false_eq_true, if_false]
  by_cases h1 : i < j
  · simp [h1, show i ≤ j by omega]
  · by_cases h2 : i = j
    · subst h2; simp
    · simp [h1, h2, show ¬ i ≤ j by omega]

theorem get_swapRows (piv : Array Nat) (b : Mat F) {m : Nat} (hb : b.size = m)
    (hp : ∀ t < piv.size, piv[t]! < m ∧ t < m) (i c : Nat) :
    (swapRows piv b).get i c = b.get (pidx piv i) c := by
  rw [swapRows_eq]; unfold Mat.get
  erw [getD_swapRowsF piv b (fun j hj => by rw [hb]; exact hp j hj) i]
  rfl

/-- The factor of an `n × n` matrix, as the steps leave it. -/
theorem luFactor_lu (A : Mat F) (n : Nat) : (luFactor A n n).lu = (steps A n n n).1 := by
  rw [luFactor_eq, min_self]

theorem luFactor_piv (A : Mat F) (n : Nat) : (luFactor A n n).piv = pivs A n n := by
  rw [luFactor_eq]

theorem luFactor_info (A : Mat F) (n : Nat) : (luFactor A n n).info = (steps A n n n).2.2 := by
  rw [luFactor_eq, min_self]

/-- `det A` is `±` the product of `U`'s diagonal, so it is nonzero exactly when
no pivot is zero. -/
theorem det_ne_zero_iff (h : PivotOK (α := F)) {A : Mat F} {n : Nat} (hA : WF A n n) :
    (toM A n n).det ≠ 0 ↔ ∀ t < n, (steps A n n n).1.get t t ≠ 0 := by
  rw [← detMat_eq_det h hA]
  unfold detMat
  dsimp only
  rw [luSign_eq, luFactor_lu]
  simp only [f_one]
  rw [foldl_prod]
  have hs : ∀ u : ℤˣ, ((u : ℤ) : F) ≠ 0 := fun u => by
    rcases Int.units_eq_one_or u with hu | hu <;> simp [hu]
  constructor
  · intro H t ht
    have := left_ne_zero_of_mul H
    exact (Finset.prod_ne_zero_iff.1 this) t (by simpa using ht)
  · intro H
    exact mul_ne_zero (Finset.prod_ne_zero_iff.2 fun t ht => H t (by simpa using ht)) (hs _)

/-- **`getrs` solves `A·X = B`** whenever `A` is invertible, over any field. -/
theorem luSolve_mul (h : PivotOK (α := F)) {A B : Mat F} {n k : Nat} (hA : WF A n n) (hB : B.size = n)
    (hdet : (toM A n n).det ≠ 0) :
    toM A n n * toM (luSolve (luFactor A n n) n B k) n k = toM B n k := by
  have hdiag := (det_ne_zero_iff h hA).1 hdet
  have hpiv := pivs_ok h hA
  have hplu := plu_of h hA n (min_self n).symm
  simp only [min_self] at hplu
  set S := (steps A n n n).1 with hS
  set B' := swapRows (pivs A n n) B with hB'
  set Y := triSolve S n true true B' k with hY
  set X := triSolve S n false false Y k with hX
  have hsol : luSolve (luFactor A n n) n B k = X := by
    unfold luSolve; rw [luFactor_lu, luFactor_piv]
  rw [hsol]
  set Lm : Matrix (Fin n) (Fin n) F := Matrix.of fun i t => Lf S i t
  set Um : Matrix (Fin n) (Fin n) F := Matrix.of fun t l => Uf S t l
  have hU : Um * toM X n k = toM Y n k := by
    ext i c
    simp only [Matrix.mul_apply, toM, Matrix.of_apply, Um]
    rw [Fin.sum_univ_eq_sum_range (fun l => Uf S i l * X.get l c) n]
    have hsv := (triSolveVec_upper S n false (Y.col n c) (size_col _ _ _) (fun _ => hdiag)).2 i i.2
    rw [getElem!_col _ _ _ i.2] at hsv
    rw [← hsv]
    apply Finset.sum_congr rfl
    intro l hl; simp at hl
    rw [tc_U, hX, get_triSolve _ _ _ _ _ _ hl c.2]
  have hL : Lm * toM Y n k = toM B' n k := by
    ext i c
    simp only [Matrix.mul_apply, toM, Matrix.of_apply, Lm]
    rw [Fin.sum_univ_eq_sum_range (fun l => Lf S i l * Y.get l c) n]
    have hsv := (triSolveVec_lower S n true (B'.col n c) (size_col _ _ _) (by simp)).2 i i.2
    rw [getElem!_col _ _ _ i.2] at hsv
    rw [← hsv]
    apply Finset.sum_congr rfl
    intro l hl; simp at hl
    rw [tc_L, hY, get_triSolve _ _ _ _ _ _ hl c.2]
  set σ := swapPerm (pivs A n n) n (List.range (pivs A n n).size)
  have hσ : ∀ c : Fin n, (σ c : Nat) = pidx (pivs A n n) c :=
    fun c => swapPerm_apply _ _ (fun j hj => hpiv j (List.mem_range.1 hj)) c
  rw [← hplu, Matrix.mul_assoc, Matrix.mul_assoc, hU, hL]
  ext r c
  simp only [Matrix.mul_apply, luPLU_P h hA]
  simp only [toM, Matrix.of_apply, hB', get_swapRows _ B hB hpiv, ← hσ]
  have := Equiv.sum_comp σ (fun x : Fin n => (if (x : Nat) = r then (1 : F) else 0) * B.get x c)
  rw [this]
  simp [Fin.val_inj]

/-- **`inv` is the inverse**: for an invertible `A` it returns some `X` with
`A·X = X·A = I`, and for a singular one it returns `none`. -/
theorem invMat_spec (h : PivotOK (α := F)) {A : Mat F} {n : Nat} (hA : WF A n n) :
    match invMat A n with
    | some X => toM A n n * toM X n n = 1 ∧ toM X n n * toM A n n = 1
    | none => (toM A n n).det = 0 := by
  have hinfo := info_steps h hA n le_rfl
  have hdet := det_ne_zero_iff h hA
  unfold invMat
  dsimp only
  rw [luFactor_info]
  by_cases hz : (steps A n n n).2.2 = 0
  · have hd : (toM A n n).det ≠ 0 := hdet.2 (hinfo.1 hz)
    simp only [hz, bne_self_eq_false, Bool.false_eq_true, if_false]
    have hI : toM (Mat.eye n : Mat F) n n = 1 := by
      ext i j
      simp only [toM, Matrix.of_apply, Mat.eye, get_build _ _ _ i.2 j.2, Matrix.one_apply, Fin.ext_iff,
        f_one, f_zero]
      by_cases hij : (i : Nat) = j <;> simp [hij]
    have hAX := luSolve_mul h hA (k := n) (B := Mat.eye n) (by simp [Mat.eye, Mat.build]) hd
    rw [hI] at hAX
    exact ⟨hAX, mul_eq_one_comm.1 hAX⟩
  · have : (steps A n n n).2.2 != 0 := by simpa using hz
    simp only [this, if_true]
    by_contra hd
    exact hz (hinfo.2 (hdet.1 hd))

theorem invMat_mul (h : PivotOK (α := F)) {A X : Mat F} {n : Nat} (hA : WF A n n) (hX : invMat A n = some X) :
    toM A n n * toM X n n = 1 ∧ toM X n n * toM A n n = 1 := by
  have := invMat_spec h hA; rw [hX] at this; exact this

theorem invMat_eq_none_iff (h : PivotOK (α := F)) {A : Mat F} {n : Nat} (hA : WF A n n) :
    invMat A n = none ↔ (toM A n n).det = 0 := by
  have := invMat_spec h hA
  cases hX : invMat A n with
  | none => rw [hX] at this; simpa using this
  | some X =>
    rw [hX] at this
    simp only [reduceCtorEq, false_iff]
    intro hd
    have := congrArg Matrix.det this.1
    rw [Matrix.det_mul, hd, zero_mul, Matrix.det_one] at this
    exact zero_ne_one this

end Field

end AtenModel.Linalg.Proofs
