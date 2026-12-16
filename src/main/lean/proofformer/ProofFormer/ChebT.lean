import ProofFormer.Cheb
import ProofFormer.Lower
import ProofFormer.TensorSuite

/-!
# The continuous block on a tensor backend (roadmap phase T2)

`CSeq.block` keeps a `d`-channel function on `[-1, 1]` as `n` Chebyshev
coefficients per channel. Every step of it is linear in the coefficients except
the softmax and the MLP, and those already run row by row. So the block is a
tensor program over `[n, d]` coefficient tensors with three constant `n × n`
matrices:

* `W`, the weights `∫ T_j T_k`, which turn `∫ A(x, y) v(y) dy` into `A W v`;
* `E`, evaluation at the Chebyshev nodes (`E j k = T_k(x_j)`);
* `I`, interpolation back to coefficients (the discrete Chebyshev transform).

`CSeq.blockT` is that program over any `Backend`. It is checked against
`CSeq.block` on random inputs (`ProofFormer.TensorSuiteMain`); the two group their
sums differently (`A (W v)` against `(A W) v`), so they agree to rounding, not
bit for bit. The approximation error of the truncated series is the same on both
sides and is not what is compared.

Core Lean only.
-/

namespace ProofFormer

open ProofFormer.Backend

namespace CSeq
variable {n d k h : Nat}

/-- Coefficients as rows, channels as columns. -/
def toDense (u : CSeq n d) : Vec n (Vec d Float) :=
  Vec.ofFn fun j => Vec.ofFn fun c => (u.get c).coeff.get j

def ofDense (x : Vec n (Vec d Float)) : CSeq n d :=
  Vec.ofFn fun c => ⟨Vec.ofFn fun j => (x.get j).get c⟩

/-- `W j k = ∫_{-1}^{1} T_j T_k`. -/
def weightMat (n : Nat) : Vec n (Vec n Float) :=
  Vec.ofFn fun j => Vec.ofFn fun k => chebWeight j.val k.val

/-- `E j k = T_k(x_j)`: coefficients to values at the nodes. -/
def evalMat (n : Nat) : Vec n (Vec n Float) :=
  Vec.ofFn fun j => Vec.ofFn fun k => chebT (CFun.node n j) k.val

/-- `I k j = (2 or 1)/n · T_k(x_j)`: values at the nodes to coefficients. -/
def interpMat (n : Nat) : Vec n (Vec n Float) :=
  Vec.ofFn fun k => Vec.ofFn fun j =>
    (if k.val = 0 then 1.0 else 2.0) * chebT (CFun.node n j) k.val / n.toFloat

/-- The continuous block as a tensor program: `U` holds the coefficients
(`[n, d]`), and `W`, `E`, `I` are `weightMat`, `evalMat`, `interpMat`. -/
def blockT {T : List Nat → Type} [Backend T Float] (blk : BlockT T d k h) (W E I : T [n, n])
    (scale : Float) (U : T [n, d]) : T [n, d] :=
  let qs := linear blk.wq U
  let ks := linear blk.wk U
  let vs := linear blk.wv U
  let att := mix (softmaxRows scale (scores qs ks)) (mix W vs)
  let ys := add U att
  let Y := mix E ys
  mix I (add Y (blk.mlp Y))

/-- Run `blockT` on backend `T` and compare with `CSeq.block`: the largest
difference in any coefficient. -/
def checkBlockT (T : List Nat → Type) [Backend T Float] (blk : Block (Vec d) (Vec k) (Vec h) Float)
    (scale : Float) (u : CSeq n d) : Float :=
  let t : BlockT T d k h := BlockT.ofBlock blk
  let m (x : Vec n (Vec n Float)) : T [n, n] := Backend.ofDense (T := T) (s := [n, n]) x
  let out : Vec n (Vec d Float) :=
    Backend.toDense (T := T) (blockT t (m (weightMat n)) (m (evalMat n)) (m (interpMat n)) scale
      (Backend.ofDense (T := T) (s := [n, d]) (CSeq.toDense u)))
  TensorSuite.maxDiff [n, d] out (CSeq.toDense (CSeq.block blk scale u))

end CSeq

end ProofFormer
