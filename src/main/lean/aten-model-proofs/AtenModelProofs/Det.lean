import Mathlib.LinearAlgebra.Matrix.Block
import AtenModelProofs.LU

/-!
# The model's determinant is the determinant

`detMat` is `linalg_det`: the product of `U`'s diagonal, times the sign of the
row swaps. From `P·L·U = A`, `det A = det P · det L · det U`; `L` is unit lower
triangular, `U` is upper triangular, and `P` is the permutation the swaps make,
whose determinant is its sign. So `detMat A = det A` for every square matrix
over any field (`detMat_eq_det`), and the laws `Exact.lean` checks on fixed
matrices follow from Mathlib's: `det(A·B) = det A · det B` and `det Aᵀ = det A`.
-/

namespace AtenModel.Linalg.Proofs

open Finset Matrix Equiv

variable {K : Type} [Field K] [DecidableEq K] [PivotOrder K]

/-! ## The swaps as a permutation -/

/-- Swap `j` with `piv[j]` (the identity if either is out of range). -/
def swapAt (piv : Array Nat) (m j : Nat) : Perm (Fin m) :=
  if h : piv[j]! < m ∧ j < m then swap ⟨j, h.2⟩ ⟨piv[j]!, h.1⟩ else 1

/-- The product of the swaps, first one outermost, as `pidx` applies them. -/
def swapPerm (piv : Array Nat) (m : Nat) (L : List Nat) : Perm (Fin m) :=
  L.foldr (fun j acc => swapAt piv m j * acc) 1

theorem swapPerm_apply (piv : Array Nat) {m : Nat} (L : List Nat) (hL : ∀ j ∈ L, piv[j]! < m ∧ j < m)
    (c : Fin m) : (swapPerm piv m L c : Nat) = L.foldr (fun j c => swapIdx piv[j]! j c) c := by
  induction L with
  | nil => rfl
  | cons x xs ih =>
    have hx := hL x (by simp)
    simp only [swapPerm, List.foldr_cons, Perm.mul_apply] at ih ⊢
    rw [← ih (fun j h => hL j (by simp [h]))]
    simp only [swapAt, dif_pos hx, swap_apply_def, swapIdx]
    split
    · rename_i h; simp [Fin.ext_iff] at h; simp [h]
    · rename_i h
      simp [Fin.ext_iff] at h
      split
      · rename_i h'; simp [Fin.ext_iff] at h'; simp [h', h, eq_comm]
      · rename_i h'; simp [Fin.ext_iff] at h'; simp [h', h, eq_comm]

theorem sign_swapPerm (piv : Array Nat) {m : Nat} (L : List Nat) (hL : ∀ j ∈ L, piv[j]! < m ∧ j < m) :
    Perm.sign (swapPerm piv m L) = (L.map fun j => if piv[j]! = j then (1 : ℤˣ) else -1).prod := by
  induction L with
  | nil => simp [swapPerm]
  | cons x xs ih =>
    have hx := hL x (by simp)
    simp only [swapPerm, List.foldr_cons, Perm.sign_mul, List.map_cons, List.prod_cons] at ih ⊢
    rw [ih (fun j h => hL j (by simp [h]))]
    congr 1
    simp only [swapAt, dif_pos hx, Perm.sign_swap']
    by_cases h : piv[x]! = x
    · simp [h]
    · simp [Fin.ext_iff, h, Ne.symm h]

/-- `luSign`, the model's sign of the pivots, is the sign of the permutation. -/
theorem luSign_eq (f : LU K) :
    luSign f = ((List.range f.piv.size).map fun j => if f.piv[j]! = j then (1 : ℤˣ) else -1).prod := by
  unfold luSign
  have : ∀ (L : List Nat) (s : K), L.foldl (fun s j => if (f.piv[j]! != j) = true then -s else s) s =
      s * (((L.map fun j => if f.piv[j]! = j then (1 : ℤˣ) else -1).prod : ℤˣ) : K) := by
    intro L
    induction L with
    | nil => intro s; simp
    | cons x xs ih =>
      intro s
      rw [List.foldl_cons, ih, List.map_cons, List.prod_cons]
      by_cases h : f.piv[x]! = x
      · simp [h]
      · simp [h]
  rw [this, show (Fieldish.one : K) = 1 from rfl, one_mul]

/-! ## `detMat = det` -/

theorem foldl_prod (k : Nat) (f : Nat → K) :
    (List.range k).foldl (fun p i => p * f i) 1 = ∏ i ∈ range k, f i := by
  induction k with
  | zero => simp
  | succ k ih => rw [List.range_succ, List.foldl_append, ih, Finset.prod_range_succ]; rfl

/-- **The model's `linalg_det` is the determinant**, for every square matrix over
any field. -/
theorem detMat_eq_det (h : PivotOK (α := K)) {A : Mat K} {n : Nat} (hA : WF A n n) :
    detMat A n = (toM A n n).det := by
  have hpiv := pivs_ok h hA
  set S := (steps A n n (min n n)).1 with hS
  have hplu := plu_of h hA n (min_self n).symm
  -- `det P` is the sign of the swaps
  set σ := swapPerm (pivs A n n) n (List.range (pivs A n n).size)
  have hσ : ∀ c : Fin n, (σ c : Nat) = pidx (pivs A n n) c :=
    fun c => swapPerm_apply _ _ (fun j hj => hpiv j (List.mem_range.1 hj)) c
  have hP : toM (luPLU A n n).1 n n = (σ.permMatrix K)ᵀ := by
    ext r c
    rw [luPLU_P h hA]
    simp [Equiv.Perm.permMatrix, PEquiv.toMatrix_apply, toPEquiv_apply, Fin.ext_iff, hσ]
  have hdetP : (toM (luPLU A n n).1 n n).det = ((Perm.sign σ : ℤ) : K) := by
    rw [hP, det_transpose, det_permutation]
  -- `L` is unit lower triangular, `U` upper triangular
  have hdetL : (Matrix.of (fun (i : Fin n) (t : Fin n) => Lf S i t)).det = 1 := by
    rw [det_of_isLowerTriangular]
    · simp [Lf]
    · intro i j hij
      simp only [Matrix.of_apply, Lf]
      have : (i : Nat) < j := hij
      rw [if_neg (by omega), if_neg (by omega)]
  have hdetU : (Matrix.of (fun (t : Fin n) (l : Fin n) => Uf S t l)).det = ∏ i ∈ range n, S.get i i := by
    rw [det_of_isUpperTriangular, Finset.prod_range (fun i => S.get i i)]
    · simp [Uf]
    · intro i j hij
      simp only [Matrix.of_apply, Uf]
      have : (j : Nat) < i := hij
      rw [if_neg (by omega)]
  rw [← hplu, det_mul, det_mul, hdetP, hdetL, hdetU, mul_one]
  -- the model's side
  unfold detMat
  rw [luFactor_eq]
  simp only [min_self] at hS ⊢
  rw [← hS, luSign_eq]
  have hsign : Perm.sign σ = ((List.range (pivs A n n).size).map
      fun j => if (pivs A n n)[j]! = j then (1 : ℤˣ) else -1).prod :=
    sign_swapPerm _ _ (fun j hj => hpiv j (List.mem_range.1 hj))
  rw [hsign, show (Fieldish.one : K) = 1 from rfl, foldl_prod, mul_comm]
  simp [pivs]

/-! ## The laws -/

theorem wf_build (m n : Nat) (f : Nat → Nat → K) : WF (Mat.build m n f) m n := by
  refine ⟨by simp [Mat.build], fun i hi => ?_⟩
  simp [Mat.build]

theorem toM_transpose (a : Mat K) (m n : Nat) : toM (a.transpose m n) n m = (toM a m n)ᵀ := by
  ext i j
  simp only [toM, Mat.transpose, Matrix.of_apply, transpose_apply]
  rw [get_build _ _ _ i.2 j.2]

/-- `det(A·B) = det A · det B`, for the model's `linalg_det` and `mm`'s product. -/
theorem detMat_mul (h : PivotOK (α := K)) {a b : Mat K} {n : Nat} (ha : WF a n n) (hb : WF b n n) :
    detMat (a.mul b n n n) n = detMat a n * detMat b n := by
  rw [detMat_eq_det h (A := a.mul b n n n) (wf_build _ _ _), detMat_eq_det h ha, detMat_eq_det h hb, toM_mul, det_mul]

/-- `det Aᵀ = det A`. -/
theorem detMat_transpose (h : PivotOK (α := K)) {a : Mat K} {n : Nat} (ha : WF a n n) :
    detMat (a.transpose n n) n = detMat a n := by
  rw [detMat_eq_det h (A := a.transpose n n) (wf_build _ _ _), detMat_eq_det h ha, toM_transpose, det_transpose]

end AtenModel.Linalg.Proofs
