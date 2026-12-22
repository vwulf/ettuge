import LMProofJax.Bert
import LMProofJax.Mla
import LMProof.MambaLower

/-!
# Mamba (A8) as StableHLO

`mambaOps : Lower.MambaOps B Val`, traced into the same program as `Lower.Ops`:

* `conv`: the bias, plus `K` shifted copies of the input (`concatenate` of
  zero rows and a `slice`), each times one column of the weights;
* `silu` is `x · 1/(1 + e⁻ˣ)`; `softplus` is `select(x > 20, x, log(1 + eˣ))`;
* `scan`: the steps `exp(dt ⊗ A)` and `(dt ⊙ u) ⊗ B` over the whole
  `n × di × N` state, then a log-depth doubling scan along time (each round
  composes every step with the one `s` back, `s = 1, 2, 4, …`), then
  `Σ_s C ⊙ h + D ⊙ u` by `reduce`.

Forward only, like BERT: results are recorded as `noGrad`.
-/

namespace LMProof.Jax

open LMProof LMProof.Model

def noGradMamba (v : Val) : B Val := do
  record v (.noGrad "Mamba") []
  return v

/-- `x` moved down `k` rows along dimension 0, zeros in front (`k ≤ rows`). -/
def shiftDown (x : Val) (k : Nat) (fill : Float) : B Val := do
  let n := x.shape.getD 0 0
  if k == 0 then return x
  let pad ← splat (x.shape.set 0 k) fill
  if k ≥ n then return (← slice pad 0 0 n)
  concat pad (← slice x 0 0 (n - k)) 0

instance mambaOps : Lower.MambaOps B Val where
  conv n di K x w b := do
    let s := [n, di]
    let mut acc ← bcast b [1] s
    for k in [0:K] do
      let col ← reshape (← slice w 1 k (k + 1)) [di]
      acc ← add acc (← mul (← bcast col [1] s) (← shiftDown x (K - 1 - k) 0))
    noGradMamba acc
  silu x := do
    let s := x.shape
    noGradMamba (← mul x (← div (← splat s 1) (← add (← splat s 1) (← exp (← neg x)))))
  softplus x := do
    let s := x.shape
    let big ← compareF "GT" x (← splat s 20)
    noGradMamba (← selectWhere big x (← log (← add (← splat s 1) (← exp x))))
  scan n di N u dt aLog B C D := do
    let s3 := [n, di, N]
    let A ← neg (← exp aLog)
    let mut a ← exp (← mul (← bcast dt [0, 1] s3) (← bcast A [1, 2] s3))
    let mut b ← mul (← bcast (← mul dt u) [0, 1] s3) (← bcast B [0, 2] s3)
    let mut k := 1
    while k < n do
      b ← add (← mul a (← shiftDown b k 0)) b
      a ← mul a (← shiftDown a k 1)
      k := 2 * k
    let y ← sum (← mul b (← bcast C [0, 2] s3)) [2]
    noGradMamba (← add y (← mul u (← bcast D [1] [n, di])))

end LMProof.Jax
