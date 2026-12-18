import AtenModelProofs.SolveT

/-!
# The laws for the model's own `Rat` instance

`Exact.lean` runs the LU code over `Rat` with the model's `Fieldish Rat`
instance and checks `P·L·U = A` and `det(A·B) = det A · det B` on fixed
matrices. That instance is the field instance of `ℚ` with pivoting by `ratAbs`
(`fieldish_rat`), and `ratAbs` pivoting is `PivotOK`; so the general theorems
apply, and those checks hold for every matrix.
-/

namespace AtenModel.Linalg.Proofs

open Matrix

/-- Pivoting by `|a| > |b|`, as the model's `Rat` instance does. -/
@[reducible] def ratOrder : PivotOrder ℚ := ⟨fun a b => decide (ratAbs a > ratAbs b)⟩

/-- The model's `Fieldish Rat` is `ℚ`'s field structure with `ratAbs` pivoting. -/
theorem fieldish_rat : instFieldishRat = @fieldishOfField ℚ _ _ ratOrder := by
  unfold fieldishOfField
  congr

theorem ratAbs_nonneg (a : ℚ) : 0 ≤ ratAbs a := by
  unfold ratAbs; split <;> linarith

theorem ratAbs_pos {a : ℚ} (h : a ≠ 0) : 0 < ratAbs a := by
  unfold ratAbs; split
  · linarith
  · rcases lt_or_gt_of_ne h with h' | h' <;> linarith

theorem ratAbs_zero : ratAbs 0 = 0 := by simp [ratAbs]

attribute [local instance] ratOrder

theorem rat_pivotOK : @PivotOK ℚ (@fieldishOfField ℚ _ _ ratOrder) := by
  constructor
  · intro x y hxy
    change decide (ratAbs x > ratAbs y) = true at hxy
    change decide (x = 0) = false
    simp only [decide_eq_true_eq] at hxy
    simp only [decide_eq_false_iff_not]
    intro hx; subst hx; rw [ratAbs_zero] at hxy; linarith [ratAbs_nonneg y]
  · intro x y hy hx
    change decide (y = 0) = true at hy
    change decide (x = 0) = false at hx
    change decide (ratAbs x > ratAbs y) = true
    simp only [decide_eq_true_eq, decide_eq_false_iff_not] at hx hy ⊢
    subst hy; rw [ratAbs_zero]; exact ratAbs_pos hx

/-- `P·L·U = A` for every rational matrix, with the model's own instance. -/
theorem rat_luPLU_mul {A : Mat ℚ} {m n : Nat} (hA : WF A m n) :
    let f := luPLU A m n
    toM f.1 m m * toM f.2.1 m (min m n) * toM f.2.2 (min m n) n = toM A m n := by
  rw [fieldish_rat]; exact luPLU_mul rat_pivotOK hA

/-- `linalg_det` over `Rat` is the determinant, for every square matrix. -/
theorem rat_detMat_eq_det {A : Mat ℚ} {n : Nat} (hA : WF A n n) : detMat A n = (toM A n n).det := by
  rw [fieldish_rat]; exact detMat_eq_det rat_pivotOK hA

/-- `det(A·B) = det A · det B` over `Rat`, for every pair of square matrices. -/
theorem rat_detMat_mul {a b : Mat ℚ} {n : Nat} (ha : WF a n n) (hb : WF b n n) :
    detMat (a.mul b n n n) n = detMat a n * detMat b n := by
  rw [fieldish_rat]; exact detMat_mul rat_pivotOK ha hb

/-- `det Aᵀ = det A` over `Rat`. -/
theorem rat_detMat_transpose {a : Mat ℚ} {n : Nat} (ha : WF a n n) :
    detMat (a.transpose n n) n = detMat a n := by
  rw [fieldish_rat]; exact detMat_transpose rat_pivotOK ha

/-- `getrs` over `Rat` solves `A·X = B` for every invertible `A`. -/
theorem rat_luSolve_mul {A B : Mat ℚ} {n k : Nat} (hA : WF A n n) (hB : B.size = n)
    (hdet : (toM A n n).det ≠ 0) :
    toM A n n * toM (luSolve (luFactor A n n) n B k) n k = toM B n k := by
  rw [fieldish_rat]; exact luSolve_mul rat_pivotOK hA hB hdet

/-- `inv` over `Rat` is the two-sided inverse when it returns one. -/
theorem rat_invMat_mul {A X : Mat ℚ} {n : Nat} (hA : WF A n n) (hX : invMat A n = some X) :
    toM A n n * toM X n n = 1 ∧ toM X n n * toM A n n = 1 := by
  rw [fieldish_rat] at hX; exact invMat_mul rat_pivotOK hA hX

/-- `inv` over `Rat` returns `none` exactly for the singular matrices. -/
theorem rat_invMat_eq_none_iff {A : Mat ℚ} {n : Nat} (hA : WF A n n) :
    invMat A n = none ↔ (toM A n n).det = 0 := by
  rw [fieldish_rat]; exact invMat_eq_none_iff rat_pivotOK hA

/-- Transposed `getrs` over `Rat` solves `Aᵀ·X = B` for every invertible `A`. -/
theorem rat_luSolveT_mul {A B : Mat ℚ} {n k : Nat} (hA : WF A n n) (hdet : (toM A n n).det ≠ 0) :
    (toM A n n)ᵀ * toM (luSolveT (luFactor A n n) n B k) n k = toM B n k := by
  rw [fieldish_rat]; exact luSolveT_mul rat_pivotOK hA hdet

end AtenModel.Linalg.Proofs
