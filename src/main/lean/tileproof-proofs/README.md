# tileproof-proofs: online softmax is softmax

Mathlib proofs over ℝ about the online softmax that two of
[`tileproof`](../tileproof)'s kernels run: the fused attention kernel
(`Kernels.attentionRes`) and the looped softmax example (`Examples.softmaxLoop`).
Both walk a row in blocks and keep a running maximum `m`, a normaliser `l` and an
accumulator `acc`, rescaling the old `l` and `acc` by `α = exp(m − m')` whenever a
block raises the maximum to `m'`. `TileProofProofs/OnlineSoftmax.lean` writes that
loop body over ℝ (`step`) and proves:

- `step_inv`, `run_inv`: after any sequence of blocks, with any shifts,
  `l = Σ exp(s − m)` and `acc = Σ exp(s − m)·v` over everything seen.
- `result_shift_free`, `result_eq_softmax`: `l⁻¹·acc` is the softmax-weighted
  average `Σ (exp s / Σ exp) · v`, whatever shifts were used and whatever the
  start value of `m` (the kernels start at `−∞`; over ℝ any value works because
  `l` and `acc` start at zero).
- `normalized_shift_free`: `softmaxLoop`'s second pass, `exp(s − m) / l`, is the
  softmax weight.
- `factors_le_one`: with the running maximum as the shift, every factor the
  kernel exponentiates is at most 1, so the floating-point version cannot overflow.

Keys past the end of the row are masked to `−∞` in the kernels and contribute
`exp(−∞) = 0`; here a block is simply the list of real keys. The proofs are about
the algorithm over ℝ, not about Float rounding, which the example farm measures
(worst 2.2e-16 against the plain-Lean reference over 500 seeds).

The memory-side facts (masked loads and stores, the grid and loop coverage) are
in core Lean in [`tileproof/TileProof/Bounds.lean`](../tileproof/TileProof/Bounds.lean)
and [`Semantics.lean`](../tileproof/TileProof/Semantics.lean); this package only
needs Mathlib for ℝ and `exp`.

## Build

```sh
lake exe cache get   # Mathlib 285667a, the same pin as ../aten-model-proofs
lake build
lake env lean scripts/axioms.lean   # only propext, Classical.choice, Quot.sound
```

CI: `.github/workflows/tileproof-proofs.yml`.
