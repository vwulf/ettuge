import Mathlib.Analysis.SpecialFunctions.Exp
import Mathlib.Algebra.BigOperators.Group.List.Basic

/-!
# Online softmax, over ℝ

The fused attention kernel (`TileProof.Kernels.attentionRes`) and the looped
softmax example (`TileProof.Examples.softmaxLoop`) never hold a whole row of
scores. They walk the row in blocks and keep three numbers per row: the
largest score seen `m`, the normaliser `l = Σ exp (s - m)` and the
accumulator `acc = Σ exp (s - m) • v`. When a block raises the maximum to
`m'`, the old `l` and `acc` are rescaled by `α = exp (m - m')`.

This file proves, for real numbers and values `v` in any real vector space,
that the rescaling keeps `l` and `acc` equal to the sums at the current
shift (`step_inv`, `run_inv`), that the final `l⁻¹ • acc` is the
softmax-weighted average whatever shift the walk ended on
(`result_eq_softmax`), and that with the running maximum every factor the
kernel exponentiates is at most `1` (`factors_le_one`), which is why the
floating-point version cannot overflow. The proof is reverse-engineered from
the kernels: `step` is the loop body of `attentionRes` written over ℝ.
-/

open Real

noncomputable section

namespace TileProofProofs

variable {V : Type*} [AddCommGroup V] [Module ℝ V]

/-- The per-row state of the online softmax. -/
structure St (V : Type*) where
  /-- Largest score so far (any start value works, see `init_inv`). -/
  m : ℝ
  /-- Normaliser. -/
  l : ℝ
  /-- Weighted sum of values. -/
  acc : V

/-- `Σ exp (s - m)` over (score, value) pairs. -/
def wsum (m : ℝ) (xs : List (ℝ × V)) : ℝ := (xs.map fun p => exp (p.1 - m)).sum

/-- `Σ exp (s - m) • v` over (score, value) pairs. -/
def vsum (m : ℝ) (xs : List (ℝ × V)) : V := (xs.map fun p => exp (p.1 - m) • p.2).sum

/-- One block: move the shift to `m'`, rescale by `α = exp (m - m')`, add the block. -/
def step (st : St V) (m' : ℝ) (blk : List (ℝ × V)) : St V :=
  ⟨m', exp (st.m - m') * st.l + wsum m' blk, exp (st.m - m') • st.acc + vsum m' blk⟩

/-- Walk a row given as blocks, each with the shift chosen for it. -/
def run (st : St V) (bs : List (ℝ × List (ℝ × V))) : St V :=
  bs.foldl (fun st b => step st b.1 b.2) st

/-- The invariant: `l` and `acc` are the sums over what has been seen, at shift `m`. -/
def Inv (st : St V) (xs : List (ℝ × V)) : Prop :=
  st.l = wsum st.m xs ∧ st.acc = vsum st.m xs

theorem wsum_append (m : ℝ) (xs ys : List (ℝ × V)) :
    wsum m (xs ++ ys) = wsum m xs + wsum m ys := by
  simp [wsum, List.map_append, List.sum_append]

theorem vsum_append (m : ℝ) (xs ys : List (ℝ × V)) :
    vsum m (xs ++ ys) = vsum m xs + vsum m ys := by
  simp [vsum, List.map_append, List.sum_append]

/-- Rescaling moves the shift: `exp (m - m') · Σ exp (s - m) = Σ exp (s - m')`. -/
theorem wsum_shift (m m' : ℝ) (xs : List (ℝ × V)) :
    exp (m - m') * wsum m xs = wsum m' xs := by
  induction xs with
  | nil => simp [wsum]
  | cons p xs ih =>
    simp only [wsum, List.map_cons, List.sum_cons] at *
    rw [mul_add, ih, ← exp_add, show m - m' + (p.1 - m) = p.1 - m' by ring]

theorem vsum_shift (m m' : ℝ) (xs : List (ℝ × V)) :
    exp (m - m') • vsum m xs = vsum m' xs := by
  induction xs with
  | nil => simp [vsum]
  | cons p xs ih =>
    simp only [vsum, List.map_cons, List.sum_cons] at *
    rw [smul_add, ih, smul_smul, ← exp_add, show m - m' + (p.1 - m) = p.1 - m' by ring]

/-- The empty state satisfies the invariant at any start shift. Kernels start
`m` at `-inf`; over ℝ any value stands in for it, because `l` and `acc` are zero. -/
theorem init_inv (m₀ : ℝ) : Inv (⟨m₀, 0, 0⟩ : St V) [] := by
  simp [Inv, wsum, vsum]

/-- One step keeps the invariant, for any new shift `m'`. -/
theorem step_inv {st : St V} {xs : List (ℝ × V)} (h : Inv st xs) (m' : ℝ)
    (blk : List (ℝ × V)) : Inv (step st m' blk) (xs ++ blk) := by
  obtain ⟨hl, ha⟩ := h
  refine ⟨?_, ?_⟩
  · show exp (st.m - m') * st.l + wsum m' blk = wsum m' (xs ++ blk)
    rw [hl, wsum_shift, wsum_append]
  · show exp (st.m - m') • st.acc + vsum m' blk = vsum m' (xs ++ blk)
    rw [ha, vsum_shift, vsum_append]

/-- The whole walk keeps the invariant over the concatenated blocks. -/
theorem run_inv {st : St V} {xs : List (ℝ × V)} (h : Inv st xs)
    (bs : List (ℝ × List (ℝ × V))) : Inv (run st bs) (xs ++ bs.flatMap Prod.snd) := by
  induction bs generalizing st xs with
  | nil => simpa [run] using h
  | cons b bs ih =>
    have := ih (step_inv h b.1 b.2)
    simpa [run, List.flatMap_cons, List.append_assoc] using this

/-- What the kernel returns does not depend on the shift: it is the
unshifted `(Σ exp s)⁻¹ • Σ exp s • v`. -/
theorem result_shift_free {st : St V} {xs : List (ℝ × V)} (h : Inv st xs) :
    st.l⁻¹ • st.acc = (wsum 0 xs)⁻¹ • vsum 0 xs := by
  obtain ⟨hl, ha⟩ := h
  rw [hl, ha, ← wsum_shift 0 st.m, ← vsum_shift 0 st.m, smul_smul, mul_inv,
    mul_comm (exp (0 - st.m))⁻¹, mul_assoc, inv_mul_cancel₀ (exp_pos _).ne', mul_one]

/-- The softmax-weighted average of the values. -/
def softmaxAvg (xs : List (ℝ × V)) : V :=
  (xs.map fun p => (exp p.1 / (xs.map fun q => exp q.1).sum) • p.2).sum

theorem smul_vsum_zero (c : ℝ) (xs : List (ℝ × V)) :
    c • vsum 0 xs = (xs.map fun p => (c * exp p.1) • p.2).sum := by
  induction xs with
  | nil => simp [vsum]
  | cons p xs ih =>
    simp only [vsum, List.map_cons, List.sum_cons, sub_zero] at *
    rw [smul_add, ih, smul_smul]

/-- **Online softmax is softmax.** Start from the empty state at any shift, walk
the blocks with any shifts: `l⁻¹ • acc` is the softmax-weighted average of all
values seen. -/
theorem result_eq_softmax (m₀ : ℝ) (bs : List (ℝ × List (ℝ × V))) :
    let st := run (⟨m₀, 0, 0⟩ : St V) bs
    st.l⁻¹ • st.acc = softmaxAvg (bs.flatMap Prod.snd) := by
  intro st
  have h := run_inv (init_inv (V := V) m₀) bs
  rw [List.nil_append] at h
  rw [result_shift_free h, smul_vsum_zero, softmaxAvg]
  congr 1
  apply List.map_congr_left
  intro p _
  simp [wsum, div_eq_inv_mul]

/-- The second pass of `softmaxLoop`: dividing `exp (s - m)` by `l` at the
same shift gives the softmax weight, whatever the shift. -/
theorem normalized_shift_free (m s : ℝ) (xs : List (ℝ × V)) :
    exp (s - m) / wsum m xs = exp s / wsum 0 xs := by
  rw [← wsum_shift 0 m, show s - m = (0 - m) + s by ring, exp_add,
    mul_div_mul_left _ _ (exp_pos _).ne']

/-- With the running maximum as the shift (`m' ≥ m` and `m' ≥` every score of
the block), the kernel only ever exponentiates non-positive numbers, so every
factor lies in `(0, 1]`. -/
theorem factors_le_one (m m' : ℝ) (blk : List (ℝ × V)) (hm : m ≤ m')
    (hblk : ∀ p ∈ blk, p.1 ≤ m') :
    exp (m - m') ≤ 1 ∧ ∀ p ∈ blk, exp (p.1 - m') ≤ 1 := by
  refine ⟨exp_le_one_iff.mpr (by linarith), fun p hp => exp_le_one_iff.mpr ?_⟩
  have := hblk p hp
  linarith

end TileProofProofs

end
