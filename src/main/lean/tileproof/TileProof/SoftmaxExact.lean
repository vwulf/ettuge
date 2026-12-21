import TileProof.AttentionExact

/-!
# The online softmax, over exact arithmetic with `-∞`

`TileProof.AttentionExact` says the kernel's loop computes the recurrence
`mR`, `lR`, `accR`. Here that recurrence, ended after `cdiv M BN` blocks, is
`softmax(s) v` for the row's scores `s` (`attOut_eq`).

`ExactSoftmax` asks for exact arithmetic with an exponential and a `-∞`
(`ninf`, the IR's literal `-∞`): a predicate `fin` for the ordinary numbers,
closed under the operations; `-∞` below every ordinary number and not one
itself; `exp (-∞ - a) = 0`; `exp (a - b) * exp (b - c) = exp (a - c)`; and the
field laws for `*` and `/` that cancelling `exp (-m)` needs. The reals with
`-∞` adjoined (and `x / 0 = 0`) obey them, with `fin` meaning real. This is
the core-Lean counterpart of `TileProofProofs.OnlineSoftmax` (Mathlib, over
ℝ), stated about the kernel's own recurrence rather than a model of it.

Core Lean only.
-/

namespace TileProof.SoftmaxExact

open TileProof TileProof.KernelsExact TileProof.AttentionExact
open TileProof.TileOf (sumTo)

/-- Exact arithmetic with `exp` and `-∞`. -/
class ExactSoftmax (α : Type) [Scalar α] extends Exact α where
  /-- The ordinary (finite) numbers. -/
  fin : α → Prop
  fin_zero : fin Scalar.zero
  fin_add {a b : α} : fin a → fin b → fin (a + b)
  fin_sub {a b : α} : fin a → fin b → fin (a - b)
  fin_mul {a b : α} : fin a → fin b → fin (a * b)
  fin_div {a b : α} : fin a → fin b → fin (a / b)
  fin_exp {a : α} : fin a → fin (Scalar.exp a)
  ninf_not_fin : ¬ fin (ninf (α := α))
  lt_ninf_fin {a : α} : fin a → Scalar.lt ninf a = true
  lt_fin_ninf {a : α} : fin a → Scalar.lt a ninf = false
  exp_ninf_sub {a : α} : fin a → Scalar.exp (ninf - a) = Scalar.zero
  exp_sub_mul {a b c : α} : fin a → fin b → fin c →
    Scalar.exp (a - b) * Scalar.exp (b - c) = Scalar.exp (a - c)
  exp_ne_zero {a : α} : fin a → Scalar.exp a ≠ Scalar.zero
  sub_zero (a : α) : a - Scalar.zero = a
  mul_assoc (a b c : α) : a * b * c = a * (b * c)
  add_mul (a b c : α) : (a + b) * c = a * c + b * c
  add_div (a b c : α) : (a + b) / c = a / c + b / c
  zero_div (c : α) : Scalar.zero / c = Scalar.zero
  mul_div (a b c : α) : a * b / c = a / c * b
  mul_div_mul_left (a b : α) {c : α} : c ≠ Scalar.zero → c * a / (c * b) = a / b

variable {α : Type} [Scalar α] [ExactSoftmax α]

open ExactSoftmax

/-! ## Sums -/

theorem sum_mul (n : Nat) (f : Nat → α) (c : α) : sumTo n f * c = sumTo n (fun j => f j * c) := by
  induction n with
  | zero => exact Exact.zero_mul c
  | succ n ih => rw [sumTo_succ, sumTo_succ, add_mul, ih]

theorem mul_sum (n : Nat) (f : Nat → α) (c : α) : c * sumTo n f = sumTo n (fun j => c * f j) := by
  rw [Exact.mul_comm, sum_mul]; exact sumTo_congr fun _ _ => Exact.mul_comm _ _

theorem sum_div (n : Nat) (f : Nat → α) (c : α) : sumTo n f / c = sumTo n (fun j => f j / c) := by
  induction n with
  | zero => exact zero_div c
  | succ n ih => rw [sumTo_succ, sumTo_succ, add_div, ih]

omit [ExactSoftmax α] in
/-- A row fold of `+` from `0` is `sumTo`. -/
theorem foldl_add_eq_sumTo (n : Nat) (f : Nat → α) :
    (List.range n).foldl (fun a j => a + f j) Scalar.zero = sumTo n f := rfl

/-! ## The maximum, with `-∞` -/

/-- An ordinary number or `-∞`. -/
def Fn (x : α) : Prop := x = ninf ∨ fin x

theorem max_fn {a b : α} (ha : Fn a) (hb : Fn b) : Fn (BinOp.max.eval a b) := by
  show Fn (if Scalar.lt a b then b else a)
  split <;> assumption

theorem max_fin_left {a b : α} (ha : fin a) (hb : Fn b) : fin (BinOp.max.eval a b) := by
  show fin (if Scalar.lt a b then b else a)
  rcases hb with rfl | hb
  · rw [lt_fin_ninf ha]; exact ha
  · split <;> assumption

theorem max_fin_right {a b : α} (ha : Fn a) (hb : fin b) : fin (BinOp.max.eval a b) := by
  show fin (if Scalar.lt a b then b else a)
  rcases ha with rfl | ha
  · rw [lt_ninf_fin hb]; exact hb
  · split <;> assumption

/-- A running maximum from `-∞` over ordinary numbers and `-∞`s stays one of
them, and is ordinary once any ordinary number is seen. -/
theorem foldl_max_fn (L : List Nat) (f : Nat → α) (hf : ∀ j ∈ L, Fn (f j)) (a : α) (ha : Fn a) :
    Fn (L.foldl (fun a j => BinOp.max.eval a (f j)) a) := by
  induction L generalizing a with
  | nil => exact ha
  | cons j L ih =>
    exact ih (fun j hj => hf j (List.mem_cons_of_mem _ hj)) _ (max_fn ha (hf j (by simp)))

theorem foldl_max_fin (L : List Nat) (f : Nat → α) (hf : ∀ j ∈ L, Fn (f j)) (a : α) (ha : Fn a)
    (hex : fin a ∨ ∃ j ∈ L, fin (f j)) :
    fin (L.foldl (fun a j => BinOp.max.eval a (f j)) a) := by
  induction L generalizing a with
  | nil =>
    rcases hex with h | ⟨j, hj, _⟩
    · exact h
    · simp at hj
  | cons j L ih =>
    apply ih (fun j hj => hf j (List.mem_cons_of_mem _ hj)) _ (max_fn ha (hf j (by simp)))
    rcases hex with h | ⟨j', hj', hfj'⟩
    · exact Or.inl (max_fin_left h (hf j (by simp)))
    · rcases List.mem_cons.mp hj' with rfl | hj'
      · exact Or.inl (max_fin_right ha hfj')
      · exact Or.inr ⟨j', hj', hfj'⟩

/-! ## The invariant -/

section Row
variable (q k v : MatOf α) (scale : α) (BN BK M r : Nat)

/-- Row `r`'s score for key `j`, before masking. -/
def sc (j : Nat) : α := (sumTo BK fun l => q.read r (0 + l) * k.read j (0 + l)) / scale

/-- Row `r`'s score for key `j`, `-∞` past the last key. -/
def sg (j : Nat) : α := if j < M then sc q k scale BK r j else ninf

omit [ExactSoftmax α] in
theorem score_eq (t j : Nat) : score q k scale BN BK M t r j = sg q k scale BK M r (t * BN + j) := rfl

variable {q k v scale BN BK M r}

theorem sg_fn (hfin : ∀ j, j < M → fin (sc q k scale BK r j)) (j : Nat) : Fn (sg q k scale BK M r j) := by
  unfold sg; split
  · exact Or.inr (hfin j (by assumption))
  · exact Or.inl rfl

theorem term_rescale {x m m' : α} (hx : Fn x) (hm : fin m) (hm' : fin m') :
    Scalar.exp (x - m) * Scalar.exp (m - m') = Scalar.exp (x - m') := by
  rcases hx with rfl | hx
  · rw [exp_ninf_sub hm, Exact.zero_mul, exp_ninf_sub hm']
  · exact exp_sub_mul hx hm hm'

theorem blockMax_fn (hfin : ∀ j, j < M → fin (sc q k scale BK r j)) (t : Nat) :
    Fn (blockMax q k scale BN BK M t r) :=
  foldl_max_fn _ _ (fun j _ => by rw [score_eq]; exact sg_fn hfin _) _ (Or.inl rfl)

/-- Row `r` after `t + 1` blocks: the maximum is an ordinary number, and `l`
and `acc` are the sums over the keys seen, at that shift. -/
theorem row_inv (hBN : 0 < BN) (hM : 0 < M) (hfin : ∀ j, j < M → fin (sc q k scale BK r j)) (t : Nat) :
    fin (mR q k scale BN BK M (t + 1) r) ∧
    lR q k scale BN BK M (t + 1) r =
      sumTo ((t + 1) * BN) (fun j => Scalar.exp (sg q k scale BK M r j - mR q k scale BN BK M (t + 1) r)) ∧
    ∀ d, accR q k v scale BN BK M (t + 1) r d =
      sumTo ((t + 1) * BN) (fun j => Scalar.exp (sg q k scale BK M r j - mR q k scale BN BK M (t + 1) r) *
        v.read j (0 + d)) := by
  induction t with
  | zero =>
    have hbm : fin (blockMax q k scale BN BK M 0 r) := by
      refine foldl_max_fin _ _ (fun j _ => by rw [score_eq]; exact sg_fn hfin _) _ (Or.inl rfl)
        (Or.inr ⟨0, List.mem_range.mpr hBN, ?_⟩)
      rw [score_eq]; unfold sg; simpa [show 0 < M by omega] using hfin 0 hM
    have hm1 : fin (mR q k scale BN BK M 1 r) := max_fin_right (Or.inl rfl) hbm
    refine ⟨hm1, ?_, fun d => ?_⟩
    · rw [lR, lR, Exact.ofFloat_zero, Exact.zero_mul, Exact.zero_add, foldl_add_eq_sumTo, Nat.one_mul]
      exact sumTo_congr fun j _ => by simp [pw, score_eq]
    · rw [accR, accR, Exact.ofFloat_zero, Exact.zero_mul, Exact.zero_add, Nat.one_mul]
      exact sumTo_congr fun j _ => by simp [pw, score_eq]
  | succ t ih =>
    obtain ⟨hm, hl, hacc⟩ := ih
    have hm' : fin (mR q k scale BN BK M (t + 2) r) := max_fin_left hm (blockMax_fn hfin _)
    refine ⟨hm', ?_, fun d => ?_⟩
    · rw [lR, hl, sum_mul, foldl_add_eq_sumTo, show (t + 1 + 1) * BN = (t + 1) * BN + BN by
        rw [Nat.succ_mul], sumTo_add]
      congr 1
      · exact sumTo_congr fun j _ => by
          rw [alpha]; exact term_rescale (sg_fn hfin j) hm hm'
    · rw [accR, hacc d, sum_mul, show (t + 1 + 1) * BN = (t + 1) * BN + BN by rw [Nat.succ_mul], sumTo_add]
      congr 1
      · exact sumTo_congr fun j _ => by
          rw [alpha, mul_assoc, Exact.mul_comm (v.read _ _), ← mul_assoc,
            term_rescale (sg_fn hfin j) hm hm']

/-- **The online softmax computes softmax.** After all `cdiv M BN` blocks,
`acc / l + res` is `Σ_{j<M} (exp sⱼ / Σ exp s) vⱼ + res`, for the row's
plain scores `sⱼ` (no shift, no mask). -/
theorem attOut_eq (res : MatOf α) (hBN : 0 < BN) (hM : 0 < M)
    (hfin : ∀ j, j < M → fin (sc q k scale BK r j)) (d : Nat) :
    attOut q k v res scale BN BK M r d =
      sumTo M (fun j => Scalar.exp (sc q k scale BK r j) /
          sumTo M (fun j' => Scalar.exp (sc q k scale BK r j')) * v.read j (0 + d)) +
        res.read r (0 + d) := by
  have hT : 0 < cdiv (M - 0) BN := by
    have := owner_lt hBN (show 0 < M - 0 by omega); simpa using this
  obtain ⟨n, hn⟩ : ∃ n, cdiv (M - 0) BN = n + 1 := ⟨cdiv (M - 0) BN - 1, by omega⟩
  have hcover : M ≤ (n + 1) * BN := by rw [← hn]; have := le_cdiv_mul (R := M - 0) hBN; omega
  obtain ⟨hm, hl, hacc⟩ := row_inv (v := v) hBN hM hfin n
  unfold attOut
  rw [hn, hl, hacc d]
  generalize mR q k scale BN BK M (n + 1) r = m at hm
  -- drop the keys past `M`
  have hpad : ∀ j, M ≤ j → Scalar.exp (sg q k scale BK M r j - m) = Scalar.zero := fun j hj => by
    unfold sg; rw [ite_eq_right_iff.mpr (fun h => absurd h (by omega))]; exact exp_ninf_sub hm
  rw [sumTo_trunc _ hcover fun j hj _ => hpad j hj,
    sumTo_trunc _ hcover fun j hj _ => by rw [hpad j hj, Exact.zero_mul]]
  -- `exp (s - m) = exp s * c`
  have hc : fin (Scalar.zero - m) := fin_sub fin_zero hm
  have hsplit : ∀ j, j < M → Scalar.exp (sg q k scale BK M r j - m) =
      Scalar.exp (sc q k scale BK r j) * Scalar.exp (Scalar.zero - m) := fun j hj => by
    unfold sg; rw [ite_eq_left_iff.mpr (fun h => absurd hj h), ← exp_sub_mul (hfin j hj) fin_zero hm, sub_zero]
  have hA : (sumTo M fun j => Scalar.exp (sg q k scale BK M r j - m) * v.read j (0 + d)) =
      Scalar.exp (Scalar.zero - m) * sumTo M (fun j => Scalar.exp (sc q k scale BK r j) * v.read j (0 + d)) := by
    rw [mul_sum]
    exact sumTo_congr fun j hj => by
      rw [hsplit j hj, Exact.mul_comm (Scalar.exp (sc _ _ _ _ _ _)), mul_assoc]
  have hL : (sumTo M fun j => Scalar.exp (sg q k scale BK M r j - m)) =
      Scalar.exp (Scalar.zero - m) * sumTo M (fun j => Scalar.exp (sc q k scale BK r j)) := by
    rw [mul_sum]
    exact sumTo_congr fun j hj => by rw [hsplit j hj, Exact.mul_comm]
  rw [hA, hL, mul_div_mul_left _ _ (exp_ne_zero hc), sum_div]
  congr 1
  exact sumTo_congr fun j _ => mul_div _ _ _

end Row

end TileProof.SoftmaxExact
