import AtenModelProofs.Solve

/-!
# The transposed solve

`getrs` with a transpose solves `Aᵀ·X = B` from `A = P·L·U`: `Uᵀ·Y = B`
(lower triangular), then `Lᵀ·Z = Y` (upper, unit diagonal), then `X = P·Z`,
which undoes the row swaps in reverse order (`luSolveT_mul`).
-/

namespace AtenModel.Linalg.Proofs
variable {α : Type} [Fieldish α]

section Rows
variable {β : Type}

/-- Any sequence of the pivot swaps: row `c` of the result holds the row of
`b` that the swaps, read back to front, send `c` to. -/
theorem getD_foldl_swapRow [Inhabited β] (piv : Array Nat) :
    ∀ (L : List Nat) (b : Array β), (∀ j ∈ L, piv[j]! < b.size ∧ j < b.size) → ∀ c,
      (L.foldl (fun b j => if piv[j]! != j then swapRow b piv[j]! j else b) b).getD c default =
        b.getD (L.foldr (fun j c => swapIdx piv[j]! j c) c) default := by
  intro L
  induction L with
  | nil => intro b _ c; rfl
  | cons x xs ih =>
    intro b hb c
    have hx := hb x (by simp)
    rw [List.foldl_cons, ih]
    · rw [List.foldr_cons]
      split
      · exact getD_swapRow b hx.1 hx.2 _
      · rename_i h; simp at h; simp [swapIdx, h]; split <;> simp_all
    · intro j hj; split <;> simp [size_swapRow, hb j (by simp [hj])]

/-- The row map of the swaps applied back to front. -/
def pidxR (piv : Array Nat) (c : Nat) : Nat :=
  (List.range piv.size).reverse.foldr (fun j c => swapIdx piv[j]! j c) c

theorem swapRows_rev_eq [Inhabited β] (piv : Array Nat) (b : Array (Array β)) :
    swapRows piv b (reverse := true) =
      (List.range piv.size).reverse.foldl (fun b j => if piv[j]! != j then swapRow b piv[j]! j else b) b := by
  simp only [swapRows, swapRow, Id.run, List.forIn_pure_yield_eq_foldl, ite_yield, if_true]
  rfl

/-- Undoing the swaps back to front undoes `pidx`. -/
theorem pidxR_pidx (piv : Array Nat) (c : Nat) : pidxR piv (pidx piv c) = c := by
  unfold pidxR pidx
  generalize List.range piv.size = L
  induction L generalizing c with
  | nil => rfl
  | cons x xs ih =>
    rw [List.reverse_cons, List.foldr_append, List.foldr_cons, List.foldr_cons, List.foldr_nil,
      swapIdx_swapIdx, ih]

end Rows

section Field
open Finset Matrix
variable {F : Type} [Field F] [DecidableEq F] [PivotOrder F]

theorem get_swapRows_rev (piv : Array Nat) (b : Mat F) {m : Nat} (hb : b.size = m)
    (hp : ∀ t < piv.size, piv[t]! < m ∧ t < m) (i c : Nat) :
    (swapRows piv b (reverse := true)).get i c = b.get (pidxR piv i) c := by
  rw [swapRows_rev_eq]; unfold Mat.get
  erw [getD_foldl_swapRow piv _ b (fun j hj => by rw [hb]; exact hp j (by simpa using hj)) i]
  rfl

theorem size_triSolve (t : Mat F) (n : Nat) (lower unit : Bool) (b : Mat F) (k : Nat) :
    (triSolve t n lower unit b k).size = n := by
  simp [triSolve, Mat.ofCols, Mat.build]

/-- `Uᵀ`, as `luSolveT` builds it, read as a lower triangle. -/
theorem tc_Ut (S : Mat F) (n : Nat) {i j : Nat} (hi : i < n) (hj : j < n) :
    Tc ((S.tri n true).transpose n n) true false i j = Uf S j i := by
  unfold Tc Uf Mat.transpose Mat.tri
  rw [get_build _ _ _ hi hj, get_build _ _ _ hj hi]
  simp only [if_true, f_zero]
  by_cases h1 : j < i
  · simp [h1, show j ≤ i by omega]
  · by_cases h2 : i = j
    · subst h2; simp [get_build _ _ _ hi hi]
    · simp [h1, h2, show ¬ j ≤ i by omega]

/-- `Lᵀ`, as `luSolveT` builds it, read as a unit upper triangle. -/
theorem tc_Lt (S : Mat F) (n : Nat) {i j : Nat} (hi : i < n) (hj : j < n) :
    Tc (S.transpose n n) false true i j = Lf S j i := by
  unfold Tc Lf Mat.transpose
  rw [get_build _ _ _ hi hj]
  simp only [Bool.false_eq_true, if_false, if_true]

/-- **Transposed `getrs` solves `Aᵀ·X = B`** whenever `A` is invertible, over any field. -/
theorem luSolveT_mul (h : PivotOK (α := F)) {A B : Mat F} {n k : Nat} (hA : WF A n n)
    (hdet : (toM A n n).det ≠ 0) :
    (toM A n n)ᵀ * toM (luSolveT (luFactor A n n) n B k) n k = toM B n k := by
  have hdiag := (det_ne_zero_iff h hA).1 hdet
  have hpiv := pivs_ok h hA
  have hplu := plu_of h hA n (min_self n).symm
  simp only [min_self] at hplu
  set S := (steps A n n n).1 with hS
  set Y := triSolve ((S.tri n true).transpose n n) n true false B k with hY
  set Z := triSolve (S.transpose n n) n false true Y k with hZ
  set X := swapRows (pivs A n n) Z (reverse := true) with hX
  have hsol : luSolveT (luFactor A n n) n B k = X := by
    unfold luSolveT; rw [luFactor_lu, luFactor_piv]
  rw [hsol]
  set Lm : Matrix (Fin n) (Fin n) F := Matrix.of fun i t => Lf S i t
  set Um : Matrix (Fin n) (Fin n) F := Matrix.of fun t l => Uf S t l
  set P := toM (luPLU A n n).1 n n
  -- `Uᵀ·Y = B`
  have hU : Umᵀ * toM Y n k = toM B n k := by
    ext i c
    simp only [Matrix.mul_apply, Matrix.transpose_apply, toM, Matrix.of_apply, Um]
    rw [Fin.sum_univ_eq_sum_range (fun l => Uf S l i * Y.get l c) n]
    have hsv := (triSolveVec_lower ((S.tri n true).transpose n n) n false (B.col n c) (size_col _ _ _)
      (fun _ t ht => by
        rw [show ((S.tri n true).transpose n n).get t t = Tc ((S.tri n true).transpose n n) true false t t by
          unfold Tc; simp, tc_Ut S n ht ht]
        unfold Uf; simpa using hdiag t ht)).2 i i.2
    rw [getElem!_col _ _ _ i.2] at hsv
    rw [← hsv]
    apply Finset.sum_congr rfl
    intro l hl; simp at hl
    rw [tc_Ut S n i.2 hl, hY, get_triSolve _ _ _ _ _ _ hl c.2]
  -- `Lᵀ·Z = Y`
  have hL : Lmᵀ * toM Z n k = toM Y n k := by
    ext i c
    simp only [Matrix.mul_apply, Matrix.transpose_apply, toM, Matrix.of_apply, Lm]
    rw [Fin.sum_univ_eq_sum_range (fun l => Lf S l i * Z.get l c) n]
    have hsv := (triSolveVec_upper (S.transpose n n) n true (Y.col n c) (size_col _ _ _) (by simp)).2 i i.2
    rw [getElem!_col _ _ _ i.2] at hsv
    rw [← hsv]
    apply Finset.sum_congr rfl
    intro l hl; simp at hl
    rw [tc_Lt S n i.2 hl, hZ, get_triSolve _ _ _ _ _ _ hl c.2]
  -- `Pᵀ·X = Z`
  have hP : Pᵀ * toM X n k = toM Z n k := by
    ext c col
    simp only [Matrix.mul_apply, Matrix.transpose_apply, P, luPLU_P h hA]
    simp only [toM, Matrix.of_apply, hX, get_swapRows_rev _ Z (size_triSolve _ _ _ _ _ _) hpiv]
    rw [Finset.sum_eq_single ⟨pidx (pivs A n n) c, pidx_lt hpiv c.2⟩]
    · simp [pidxR_pidx]
    · intro r _ hr; rw [if_neg]; · simp
      intro e; exact hr (Fin.ext e.symm)
    · intro hh; exact absurd (Finset.mem_univ _) hh
  rw [← hplu, Matrix.transpose_mul, Matrix.transpose_mul, Matrix.mul_assoc, Matrix.mul_assoc, hP, hL, hU]

end Field

end AtenModel.Linalg.Proofs
