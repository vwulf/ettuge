import TileProof.Block
import TileProof.Decoder
import LMProof.Ops

/-!
# The decoder as tileproof kernel launches

`ops : Lower.Ops (Except String) FloatArray`: every operation of the A1 decoder
that computes is a launch of a tileproof kernel, run in tileproof's Lean
interpreter (`TileProof.runProgram`):

| Operation | Kernel |
| --- | --- |
| every projection, the LM head | `Kernels.linear` |
| RMSNorm | `Decoder.rmsnorm` |
| RoPE | `Decoder.rope` |
| attention, per sequence and head | `Decoder.causalAttention` |
| SwiGLU, residual add, LoRA's scale | `Decoder.swiglu`, `addMat`, `scaleMat` |

What only moves data stays on the host: the embedding gather (the IR has no
indexed loads), splitting `q`, `k`, `v` into per-head matrices and merging the
heads back, the RoPE tables by position, and the `0`/`-∞` causal mask. The
loss is lmproof's `crossEntropyRows` on the host: the IR has no `log`.

These are the kernels tileproof prints as Triton, TTIR and Metal and checks under
Triton's interpreter (`tileproof-check`, `scripts/triton-check.py`), at the
same block sizes except where a size follows the model (`rope`'s half-width,
`rmsnorm`'s row block, attention's head width).
-/

namespace LMProof.Tile

open TileProof LMProof.Model

/-- Run one kernel on named matrices (its parameters' names), returning `out`. -/
def launch (k : Kernel) (mats : List (String × Mat)) (out : String)
    (scalars : List (String × Float) := []) : Except String FloatArray := do
  let mem ← runProgram mats [{ kernel := k, mats := k.mats.map fun p => (p.name, p.name), scalars }]
  return (← lookup "matrix" mem out).data

/-- Columns `c0 … c0 + w - 1` of rows `r0 … r0 + n - 1` of a `_ × width` matrix. -/
def cut (a : FloatArray) (width r0 n c0 w : Nat) : FloatArray := Id.run do
  let mut out := FloatArray.emptyWithCapacity (n * w)
  for r in [r0:r0 + n] do
    for c in [c0:c0 + w] do
      out := out.push a[r * width + c]!
  return out

/-- Write an `n × w` block into `a` at row `r0`, column `c0`. -/
def paste (a : FloatArray) (width r0 c0 n w : Nat) (b : FloatArray) : FloatArray := Id.run do
  let mut a := a
  for r in [0:n] do
    for c in [0:w] do
      a := a.set! ((r0 + r) * width + c0 + c) b[r * w + c]!
  return a

/-- The causal mask: `0` where `j ≤ i`, `-∞` elsewhere. -/
def causalMask (n : Nat) : FloatArray := Id.run do
  let mut m := FloatArray.emptyWithCapacity (n * n)
  for i in [0:n] do
    for j in [0:n] do
      m := m.push (if j ≤ i then 0 else -(1.0 / 0.0))
  return m

instance ops : Lower.Ops (Except String) FloatArray where
  embed d ids E := pure (embedRows d ids E)
  linear rows o i W x := do
    launch (Kernels.linear 16 16 16)
      [("x", ← matOf rows i x), ("w", ← matOf o i W), ("out", Mat.zeros rows o)] "out"
  rmsnorm eps rows d x w := do
    launch (Decoder.rmsnorm 16 (Kernels.blockFor d))
      [("x", ← matOf rows d x), ("w", ← matOf 1 d w), ("out", Mat.zeros rows d)] "out"
      [("dd", d.toFloat), ("eps", eps)]
  rope theta rows n heads hd x := do
    let half := hd / 2
    let (cs, sn) := ropeTables theta n hd
    -- The tables for each row's position, `r % n`.
    let byRow (t : FloatArray) := Id.run do
      let mut out := FloatArray.emptyWithCapacity (rows * half)
      for r in [0:rows] do
        for i in [0:half] do out := out.push t[(r % n) * half + i]!
      return out
    launch (Decoder.rope 16 half)
      [("x", ← matOf rows (heads * hd) x), ("c", ← matOf rows half (byRow cs)),
       ("s", ← matOf rows half (byRow sn)), ("out", Mat.zeros rows (heads * hd))] "out"
  attention batch n nh nkv hd q k v := do
    let group := nh / nkv
    let bk := Kernels.blockFor hd
    let kern := Decoder.causalAttention 16 16 bk bk
    let mask ← matOf n n (causalMask n)
    let mut out := ⟨Array.replicate (batch * n * nh * hd) 0⟩
    for b in [0:batch] do
      for h in [0:nh] do
        let qh := cut q (nh * hd) (b * n) n (h * hd) hd
        let kh := cut k (nkv * hd) (b * n) n (h / group * hd) hd
        let vh := cut v (nkv * hd) (b * n) n (h / group * hd) hd
        let o ← launch kern
          [("q", ← matOf n hd qh), ("k", ← matOf n hd kh), ("v", ← matOf n hd vh), ("mask", mask),
           ("out", Mat.zeros n hd)] "out" [("scale", 1 / Float.sqrt hd.toFloat)]
        out := paste out (nh * hd) (b * n) (h * hd) n hd o
    return out
  swiglu g u := do
    let n := g.size
    launch (Decoder.swiglu 16 16) [("g", ← matOf 1 n g), ("u", ← matOf 1 n u), ("out", Mat.zeros 1 n)] "out"
  add a b := do
    let n := a.size
    launch (Decoder.addMat 16 16) [("a", ← matOf 1 n a), ("b", ← matOf 1 n b), ("out", Mat.zeros 1 n)] "out"
  scale k x := do
    let n := x.size
    launch (Decoder.scaleMat 16 16) [("x", ← matOf 1 n x), ("out", Mat.zeros 1 n)] "out" [("k", k)]
  crossEntropy rows vocab targets l := pure ⟨#[(crossEntropyRows rows vocab targets l).1]⟩

end LMProof.Tile
