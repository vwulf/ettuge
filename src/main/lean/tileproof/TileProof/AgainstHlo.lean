import TileProof.KernelsExact
import JaxProof.Hlo

/-!
# The linear kernels are jaxproof's programs

jaxproof traces ProofFormer's block to `Hlo`, a shape-typed fragment of
StableHLO, and runs it on XLA. Its `Backend` instance writes `linear w x` as
`transpose (dotNT w x)`, `addBias x b` as `add x (bcastRow b)`, `relu a` as
`max a (splat 0)` and `add a b` as `add a b`. Here the three linear kernels'
outputs are proved equal to those programs' meanings, `Hlo.eval`:

* `linear_eq_hlo`: `linear` gives `Hlo.eval (linear w x)`;
* `linearBiasRelu_eq_hlo`: `linearBiasRelu` gives `Hlo.eval (relu (addBias (linear w x) b))`;
* `linearBiasRes_eq_hlo`: `linearBiasRes` gives `Hlo.eval (add res (addBias (linear w x) b))`,
  the MLP's residual step in `BlockT.run`.

Both sides run over the same scalar type, any with exact arithmetic
(`Exact`). The operations `Hlo.eval` needs (`0`, `max`, `exp`, and for the
gradient ops `-`, `sqrt` and `> 0`) are the interpreter's own
(`HloOps`), so `relu` means the same on both sides.

On `Float` the two sides add in different orders, which exact arithmetic
forgives and floating point does not; there the agreement is tested
(`tileproof-check`, and jaxproof's checks against XLA).

Core Lean only.
-/

namespace TileProof.AgainstHlo

open TileProof TileProof.KernelsExact ProofFormer JaxProof

variable {α : Type} [Scalar α]

/-! ## The operations `Hlo.eval` needs, from the interpreter's -/

namespace HloOps
scoped instance : Zero α := ⟨Scalar.zero⟩
scoped instance : Max α := ⟨BinOp.max.eval⟩
scoped instance : Exp α := ⟨Scalar.exp⟩
scoped instance : GradOps α := ⟨(· - ·), Scalar.sqrt, fun x => Scalar.lt Scalar.zero x⟩
end HloOps

open HloOps

/-- A matrix as a dense `n × k` tensor (entries past the matrix read `0`). -/
def MatOf.dense (m : MatOf α) (n k : Nat) : Dense α [n, k] :=
  Vec.ofFn fun i => Vec.ofFn fun j => m.read i j

/-- Row 0 of a matrix, as a vector of length `k`: the bias. -/
def MatOf.row (m : MatOf α) (k : Nat) : Dense α [k] :=
  Vec.ofFn fun j => m.read 0 j

/-- `Vec.sumFn`, the sum `Hlo.eval` uses, is `sumTo`. -/
theorem sumFn_eq_sumTo (n : Nat) (f : Nat → α) :
    Vec.sumFn (n := n) (fun l : Fin n => f l.val) = TileOf.sumTo n f := by
  induction n with
  | zero => rfl
  | succ n ih =>
    simp only [Vec.sumFn] at ih ⊢
    rw [Fin.foldl_succ_last, sumTo_succ]
    simp only [Fin.val_last, Fin.val_castSucc]
    rw [ih]

omit [Scalar α] in
theorem dense_ext {n k : Nat} {a b : Dense α [n, k]}
    (h : ∀ (i : Fin n) (j : Fin k), (a.get i).get j = (b.get i).get j) : a = b :=
  Vec.ext fun i => Vec.ext fun j => h i j

variable [Exact α]

/-- Entry `(r, c)` of jaxproof's `linear w x`. -/
theorem hlo_linear_get {N I O : Nat} (x w : MatOf α) (r : Fin N) (c : Fin O) :
    (((Hlo.eval (Backend.linear (T := Hlo α) (.lit (MatOf.dense w O I)) (.lit (MatOf.dense x N I)))).get r).get c) =
      linearSpec x w I r c := by
  simp only [Backend.linear, Hlo.eval, Vec.get_ofFn, MatOf.dense, linearSpec]
  rw [sumFn_eq_sumTo I (fun l => w.read c l * x.read r l)]
  exact sumTo_congr fun l _ => Exact.mul_comm _ _

/-- **`linear` is jaxproof's `linear`.** -/
theorem linear_eq_hlo {BM BN BK N I O : Nat} (hBM : 0 < BM) (hBN : 0 < BN) (hBK : 0 < BK)
    (x w out0 : MatOf α) (hx : x.rows = N ∧ x.cols = I) (hw : w.rows = O ∧ w.cols = I)
    (ho : out0.rows = N ∧ out0.cols = O) :
    ∃ out, (Kernels.linear BM BN BK).run
        [.mat x, .mat w, .mat out0, .size N, .size I, .size O] = .ok [("x", x), ("w", w), ("out", out)] ∧
      MatOf.dense out N O =
        Hlo.eval (Backend.linear (T := Hlo α) (.lit (MatOf.dense w O I)) (.lit (MatOf.dense x N I))) := by
  obtain ⟨out, h, hr, -⟩ := linear_run hBM hBN hBK x w out0 hx hw ho
  refine ⟨out, h, dense_ext fun r c => ?_⟩
  rw [hlo_linear_get]
  simp only [MatOf.dense, Vec.get_ofFn]
  exact hr r c r.isLt c.isLt

/-- **`linearBiasRelu` is jaxproof's `relu (addBias (linear w x) b)`.** -/
theorem linearBiasRelu_eq_hlo {BM BN BK N I O : Nat} (hBM : 0 < BM) (hBN : 0 < BN) (hBK : 0 < BK)
    (x w b out0 : MatOf α) (hx : x.rows = N ∧ x.cols = I) (hw : w.rows = O ∧ w.cols = I)
    (hb : b.rows = 1 ∧ b.cols = O) (ho : out0.rows = N ∧ out0.cols = O) :
    ∃ out, (Kernels.linearBiasRelu BM BN BK).run
        [.mat x, .mat w, .mat b, .mat out0, .size N, .size I, .size O] =
        .ok [("x", x), ("w", w), ("b", b), ("out", out)] ∧
      MatOf.dense out N O =
        Hlo.eval (Backend.relu (T := Hlo α) (Backend.addBias
          (Backend.linear (.lit (MatOf.dense w O I)) (.lit (MatOf.dense x N I))) (.lit (MatOf.row b O)))) := by
  obtain ⟨out, h, hr, -⟩ := linearBiasRelu_run hBM hBN hBK x w b out0 hx hw hb ho
  refine ⟨out, h, dense_ext fun r c => ?_⟩
  have e := hlo_linear_get (I := I) x w r c
  simp only [Backend.relu, Backend.addBias, Backend.linear] at e ⊢
  simp only [Hlo.eval, DenseOps.map2, DenseOps.splat, Vec.get_map, Vec.get_pair, Vec.get_pure, Vec.get_ofFn] at e ⊢
  rw [e]
  simp only [MatOf.dense, MatOf.row, Vec.get_ofFn]
  rw [hr r c r.isLt c.isLt]; rfl

/-- **`linearBiasRes` is jaxproof's `add res (addBias (linear w x) b)`**, the
residual step of the block's MLP. -/
theorem linearBiasRes_eq_hlo {BM BN BK N I O : Nat} (hBM : 0 < BM) (hBN : 0 < BN) (hBK : 0 < BK)
    (x w b res out0 : MatOf α) (hx : x.rows = N ∧ x.cols = I) (hw : w.rows = O ∧ w.cols = I)
    (hb : b.rows = 1 ∧ b.cols = O) (hres : res.rows = N ∧ res.cols = O) (ho : out0.rows = N ∧ out0.cols = O) :
    ∃ out, (Kernels.linearBiasRes BM BN BK).run
        [.mat x, .mat w, .mat b, .mat res, .mat out0, .size N, .size I, .size O] =
        .ok [("x", x), ("w", w), ("b", b), ("res", res), ("out", out)] ∧
      MatOf.dense out N O =
        Hlo.eval (Backend.add (T := Hlo α) (.lit (MatOf.dense res N O)) (Backend.addBias
          (Backend.linear (.lit (MatOf.dense w O I)) (.lit (MatOf.dense x N I))) (.lit (MatOf.row b O)))) := by
  obtain ⟨out, h, hr, -⟩ := linearBiasRes_run hBM hBN hBK x w b res out0 hx hw hb hres ho
  refine ⟨out, h, dense_ext fun r c => ?_⟩
  have e := hlo_linear_get (I := I) x w r c
  simp only [Backend.add, Backend.addBias, Backend.linear] at e ⊢
  simp only [Hlo.eval, DenseOps.map2, Vec.get_map, Vec.get_pair, Vec.get_ofFn] at e ⊢
  rw [e]
  simp only [MatOf.dense, MatOf.row, Vec.get_ofFn]
  rw [hr r c r.isLt c.isLt, linearBiasResSpec, Exact.add_comm (res.read _ _)]

/-! The three theorems use only the standard axioms (no `sorry`, no `native_decide`). -/

/-- info: 'TileProof.AgainstHlo.linear_eq_hlo' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms linear_eq_hlo

/-- info: 'TileProof.AgainstHlo.linearBiasRelu_eq_hlo' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms linearBiasRelu_eq_hlo

/-- info: 'TileProof.AgainstHlo.linearBiasRes_eq_hlo' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms linearBiasRes_eq_hlo

/-! ## A run over the integers

`Int` with its own `+ - * /` is exact (it obeys `Exact`'s arithmetic laws),
so a run there should match `Hlo.eval` exactly, not to a tolerance. It has
no `exp` or `sqrt` (both read as the identity, which the linear kernels never
use) and reads a float literal by truncation (`0.0` is the only one these
kernels have). -/

/-- The integers as interpreter scalars, for the check below. -/
@[reducible] def intScalar : Scalar Int where
  zero := 0
  lt a b := decide (a < b)
  exp := id
  sqrt := id
  ofFloat x := x.toInt64.toInt

section
attribute [local instance] intScalar

/-- An `r × c` integer matrix with entry `(i, j) = f i j`. -/
def intMat (r c : Nat) (f : Nat → Nat → Int) : MatOf Int :=
  ⟨r, c, Array.ofFn (n := r * c) fun k => f (k.val / c) (k.val % c), by simp⟩

/-- `linearBiasRes` with odd shapes (every block partial at some edge) on the
integers, against `Hlo.eval` of the same program. -/
def intCheck (BM BN BK N I O : Nat) : Bool :=
  let x := intMat N I fun i j => (i * 7 + j * 3 : Int) % 11 - 5
  let w := intMat O I fun i j => (i * 5 + j * 2 : Int) % 13 - 6
  let b := intMat 1 O fun _ j => (j : Int) - 2
  let res := intMat N O fun i j => (i : Int) - j
  match (Kernels.linearBiasRes BM BN BK).run
      [.mat x, .mat w, .mat b, .mat res, .mat (intMat N O fun _ _ => 0), .size N, .size I, .size O] with
  | .ok [_, _, _, _, ("out", out)] =>
    Dense.toList [N, O] (MatOf.dense out N O) ==
      Dense.toList [N, O] (Hlo.eval (Backend.add (T := Hlo Int) (.lit (MatOf.dense res N O)) (Backend.addBias
        (Backend.linear (.lit (MatOf.dense w O I)) (.lit (MatOf.dense x N I))) (.lit (MatOf.row b O)))))
  | _ => false

#guard intCheck 2 3 4 5 7 6
#guard intCheck 16 16 16 33 17 20
#guard intCheck 1 1 1 3 2 4

end

end TileProof.AgainstHlo
