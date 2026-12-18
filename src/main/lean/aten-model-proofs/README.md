# aten-model-proofs: the linear algebra laws, proved (tier M9)

Mathlib proofs about [`aten-model`](../aten-model)'s `Linalg.lean`, which this
package compiles unchanged (`srcDir = "../aten-model"`), so aten-model itself
stays core Lean and torchproof isn't pulled in.

- `Loops.lean` (core Lean): `luFactor` as a fold of `step`, what each step does
  to each entry, and the row-swap bookkeeping (`pidx`).
- `LU.lean`: the elimination invariant and `luPLU_mul` (`P·L·U = A`, any `m × n`).
- `Det.lean`: `detMat_eq_det`, `detMat_mul`, `detMat_transpose`.
- `Solve.lean`: `triSolveVec_lower`/`_upper`, `luSolve_mul` (`A·X = B` for
  invertible `A`), `invMat_mul` (`A·X = X·A = I`), `invMat_eq_none_iff`
  (`none` exactly when `det A = 0`).
- `SolveT.lean`: `luSolveT_mul` (`Aᵀ·X = B` for invertible `A`: the transposed
  `getrs`, which undoes the row swaps back to front).
- `Chol.lean` (M11): over ℝ (`Real.sqrt`, `0 < a`), `cholMat_lower`/`_upper`
  (`L·Lᵀ = A`, `L` lower triangular with a positive diagonal, for symmetric `A`),
  `cholMat_posDef` (never fails on a positive definite matrix) and
  `cholMat_isSome_iff` (succeeds exactly when `A` is positive definite).
- `QR.lean` (M12): over ℝ, `larfg_spec` (each reflector `H = I − τ·v·vᵀ` has
  `H·H = I` and sends its column to `(…, β, 0, …, 0)`), `orgqr_eq` (`orgqr`,
  hence `householder_product`, is `H₀·H₁·…·Hₖ₋₁` applied to the identity's
  first columns), and `qr_complete`/`qr_reduced` (`Q·R = A`, `Qᵀ·Q = I`, `R`
  upper triangular, in both modes).
- `Jacobi.lean` (M13): over ℝ with tolerance 0, every Jacobi step multiplies
  by a plane rotation `J` with `Jᵀ·J = I`. For `eigh`, `eighSweeps_inv` gives
  `Vᵀ·S·V = A` with `V` orthogonal after any number of sweeps, for symmetric `S`.
  When the loop stops because a sweep rotated nothing, `eighSweeps_diag` and
  `eighSweeps_spectral` give `S = V·D·Vᵀ` with `D` the returned diagonal.
  For `svd`, `hestenesSweeps_factor` gives `A = G·Vᵀ` with `V` orthogonal, and
  `hestenesSweeps_orth` says the columns of `G` are orthogonal once it stops.
  The `Float` wrappers then only sort (a column permutation) and divide `G`'s
  columns by their norms.
- `Rat.lean`: the model's `Fieldish Rat` instance is `ℚ`'s field with `ratAbs`
  pivoting, and every law above restated for it.

The laws hold over any field with a `PivotOrder` satisfying `PivotOK`.

```bash
lake exe cache get   # Mathlib's prebuilt cache
lake build
lake env lean scripts/axioms.lean
```
