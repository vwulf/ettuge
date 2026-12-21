import TileProof.SoftmaxExact
import TileProof.AgainstHlo

/-!
# The fused attention kernel is jaxproof's program

`attentionRes_eq_hlo`: over any scalar type with exact arithmetic, an
exponential and `-∞` (`ExactSoftmax`), for every shape and block size with
the head widths inside one block (`K ≤ BK`, `D ≤ BD`) and at least one key,
`attentionRes` computes what jaxproof's StableHLO program
`add res (mix (softmaxRows scale (scores q k)) v)` computes: the attention
step of `BlockT.run`. jaxproof's softmax exponentiates the scores as they
are; the kernel subtracts a running maximum, masks keys past the end with
`-∞` and rescales as the maximum grows. The proof is
`TileProof.AttentionExact` (the kernel computes the recurrence) and
`TileProof.SoftmaxExact` (the recurrence is softmax).

Core Lean only.
-/

namespace TileProof.AttentionHlo

open TileProof TileProof.KernelsExact TileProof.AttentionExact TileProof.SoftmaxExact
open TileProof.AgainstHlo TileProof.AgainstHlo.HloOps ProofFormer JaxProof
open TileProof.TileOf (sumTo)

variable {α : Type} [Scalar α] [ExactSoftmax α]

open ExactSoftmax

theorem fin_sumTo (n : Nat) (f : Nat → α) (h : ∀ j, j < n → fin (f j)) : fin (sumTo n f) := by
  induction n with
  | zero => exact fin_zero
  | succ n ih => rw [sumTo_succ]; exact fin_add (ih fun j hj => h j (by omega)) (h n (by omega))

/-- The kernel's padded score sum is the plain one over `K`. -/
theorem sc_eq {q k : MatOf α} {scale : α} {BK K : Nat} (hK : K ≤ BK) (hq : q.cols = K) (r j : Nat) :
    sc q k scale BK r j = (sumTo K fun l => q.read r l * k.read j l) / scale := by
  unfold sc
  congr 1
  simp only [Nat.zero_add]
  exact sumTo_trunc _ hK fun l hl _ => by rw [MatOf.read_of_not_lt _ (by omega), Exact.zero_mul]

/-- **`attentionRes` is jaxproof's `add res (mix (softmaxRows scale (scores q k)) v)`.** -/
theorem attentionRes_eq_hlo {BM BN BK BD N K M D : Nat} (hBM : 0 < BM) (hBN : 0 < BN)
    (hK : K ≤ BK) (hD : 0 < D) (hDB : D ≤ BD) (hM : 0 < M)
    (q k v res out0 : MatOf α) (scale : α)
    (hq : q.rows = N ∧ q.cols = K) (hk : k.rows = M ∧ k.cols = K) (hv : v.rows = M ∧ v.cols = D)
    (hres : res.rows = N ∧ res.cols = D) (ho : out0.rows = N ∧ out0.cols = D)
    (hqf : ∀ r l, fin (q.read r l)) (hkf : ∀ j l, fin (k.read j l)) (hsf : fin scale) :
    ∃ out, (Kernels.attentionRes BM BN BK BD).run
        [.mat q, .mat k, .mat v, .mat res, .mat out0, .size N, .size K, .size M, .size D, .scalar scale] =
        .ok [("q", q), ("k", k), ("v", v), ("res", res), ("out", out)] ∧
      MatOf.dense out N D =
        Hlo.eval (Backend.add (T := Hlo α) (.lit (MatOf.dense res N D))
          (Backend.mix (Backend.softmaxRows scale (Backend.scores (.lit (MatOf.dense q N K)) (.lit (MatOf.dense k M K))))
            (.lit (MatOf.dense v M D)))) := by
  obtain ⟨out, h, hr, -⟩ := attentionRes_run hBM hBN hD hDB q k v res out0 scale hq hk hv hres ho
  refine ⟨out, h, dense_ext fun r d => ?_⟩
  have hfin : ∀ j, j < M → fin (sc q k scale BK r j) := fun j _ =>
    fin_div (fin_sumTo _ _ fun l _ => fin_mul (hqf _ _) (hkf _ _)) hsf
  simp only [MatOf.dense, Vec.get_ofFn]
  rw [hr r d r.isLt d.isLt, attOut_eq res hBN hM hfin d]
  simp only [Backend.add, Backend.mix, Backend.softmaxRows, Backend.scores, softmaxRowsHlo, Hlo.eval,
    DenseOps.map2, DenseOps.map, DenseOps.splat, Vec.get_map, Vec.get_pair, Vec.get_pure, Vec.get_ofFn]
  rw [Exact.add_comm, Nat.zero_add]
  congr 1
  have hsc : ∀ j, sc q k scale BK r j =
      (Vec.sumFn (n := K) fun l : Fin K => q.read r l * k.read j l) / scale := fun j => by
    rw [sc_eq hK hq.2, sumFn_eq_sumTo K (fun l => q.read r l * k.read j l)]
  simp only [hsc]
  rw [← sumFn_eq_sumTo M (fun j' => Scalar.exp ((Vec.sumFn (n := K) fun l : Fin K => q.read r l * k.read j' l) / scale))]
  exact (sumFn_eq_sumTo M (fun j => (Scalar.exp ((Vec.sumFn (n := K) fun l : Fin K => q.read r l * k.read j l) / scale) /
    Vec.sumFn (n := M) fun j' : Fin M => Scalar.exp ((Vec.sumFn (n := K) fun l : Fin K => q.read r l * k.read j' l) / scale)) *
      v.read j d)).symm

/-- info: 'TileProof.AttentionHlo.attentionRes_eq_hlo' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms attentionRes_eq_hlo

end TileProof.AttentionHlo
