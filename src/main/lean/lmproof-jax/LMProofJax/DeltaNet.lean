import LMProofJax.Mamba
import LMProof.Qwen35Lower

/-!
# Gated DeltaNet (A9) as StableHLO

`deltaOps : Lower.DeltaOps B Val`, traced into the same program as `Lower.Ops`:

* `l2norm`: `x · 1/√(Σ x² + 10⁻⁶)`, the sum by `reduce`;
* `sigmoidMul x g`: `x · 1/(1 + e⁻ᵍ)`;
* `delta`: every token's step `S ↦ A S + B` for every value head at once,
  `A = e^g (I − β k kᵀ)` (`[n, vH, dk, dk]`) and `B = β k vᵀ`
  (`[n, vH, dk, dv]`); then a log-depth doubling scan along time, each round
  composing every step with the one `s` back by batched `dot_general`s
  (`A ← A · A₋ₛ`, `B ← A · B₋ₛ + B`, identities and zeros shifted in), so `B`
  ends as each token's state; then `o = Sᵀ q`, one more `dot_general`.

Forward only: results are recorded as `noGrad`.
-/

namespace LMProof.Jax

open LMProof LMProof.Model

def noGradDelta (v : Val) : B Val := do
  record v (.noGrad "Gated DeltaNet") []
  return v

/-- `x` moved down `k` places along dimension 0, `pad` (`k` rows of it) in front. -/
def shiftDownWith (x pad : Val) (k : Nat) : B Val := do
  let n := x.shape.getD 0 0
  if k ≥ n then return (← slice pad 0 0 n)
  concat pad (← slice x 0 0 (n - k)) 0

def sigmoidV (x : Val) : B Val := do
  let s := x.shape
  div (← splat s 1) (← add (← splat s 1) (← exp (← neg x)))

instance deltaOps : Lower.DeltaOps B Val where
  l2norm rows d x := do
    let ss ← sum (← mul x x) [1]
    let k ← div (← splat [rows] 1) (← sqrt (← add ss (← splat [rows] 1e-6)))
    noGradDelta (← mul x (← bcast k [0] [rows, d]))
  sigmoidMul x g := do noGradDelta (← mul x (← sigmoidV g))
  delta n kH vH dk dv q k v a b aLog dtB := do
    let rep := vH / kH
    let heads (t : Val) : B Val := do
      reshape (← bcast (← reshape t [n, kH, dk]) [0, 1, 3] [n, kH, rep, dk]) [n, vH, dk]
    let q ← heads q
    let k ← heads k
    let v ← reshape v [n, vH, dv]
    let s2 := [n, vH]
    let sp ← Lower.MambaOps.softplus (m := B) (← add a (← bcast dtB [1] s2))
    let g ← mul (← neg (← bcast (← exp aLog) [1] s2)) sp
    let beta ← sigmoidV b
    let sA := [n, vH, dk, dk]
    let sB := [n, vH, dk, dv]
    let eye ← arg [dk, dk] ⟨(Array.range (dk * dk)).map fun i => if i / dk == i % dk then 1 else 0⟩
    let kk ← mul (← bcast k [0, 1, 2] sA) (← bcast k [0, 1, 3] sA)
    let mut A ← mul (← bcast (← exp g) [0, 1] sA)
      (← sub (← bcast eye [2, 3] sA) (← mul (← bcast beta [0, 1] sA) kk))
    let mut Bs ← mul (← bcast beta [0, 1] sB) (← mul (← bcast k [0, 1, 2] sB) (← bcast v [0, 1, 3] sB))
    let mut s := 1
    while s < n do
      let ones ← bcast eye [2, 3] [s, vH, dk, dk]
      let zs ← splat [s, vH, dk, dv] 0
      Bs ← add (← dot A (← shiftDownWith Bs zs s) [0, 1] [0, 1] [3] [2]) Bs
      A ← dot A (← shiftDownWith A ones s) [0, 1] [0, 1] [3] [2]
      s := 2 * s
    let o ← dot Bs q [0, 1] [0, 1] [2] [2]
    noGradDelta (← reshape o [n, vH * dv])

end LMProof.Jax
