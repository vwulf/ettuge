import LMProofTile.Ops
import LMProof.MlaLower

/-!
# MLA (A4) as tileproof kernel launches

`mlaOps : Lower.MlaOps (Except String) FloatArray`. Absorbed MLA is causal
attention with one key/value head over the latents, so it needs no new
kernel:

| Operation | Kernel |
| --- | --- |
| every projection, including each head's `W_UKₕ` and `W_UVₕ` | `Kernels.linear` |
| the latent's and the query's RMSNorm | `Decoder.rmsnorm` |
| RoPE (YaRN's tables) | `Decoder.rope` |
| attention, per sequence and head, keys `kvLora + rope` wide, values `kvLora` | `Decoder.causalAttention` |
| DeepSeek's router, each routed and the shared expert | `Kernels.linear`, `Decoder.swiglu` |

On the host: column slices, joins and transposes (data movement), the
interleaved RoPE pairs put into halves before the kernel, and the routing
(`Mla.routeDs`) and combine (`Moe.dispatch`).
-/

namespace LMProof.Tile

open TileProof LMProof.Model LMProof.Lower

/-- Interleaved pairs `(x₂ᵢ, x₂ᵢ₊₁)` of each head into halves `(xᵢ, x_{half+i})`. -/
def deinterleave (rows heads hd : Nat) (x : FloatArray) : FloatArray := Id.run do
  let half := hd / 2
  let mut out := FloatArray.emptyWithCapacity x.size
  for r in [0:rows] do
    for hh in [0:heads] do
      let off := (r * heads + hh) * hd
      for i in [0:half] do out := out.push x[off + 2 * i]!
      for i in [0:half] do out := out.push x[off + 2 * i + 1]!
  return out

instance mlaOps : MlaOps (Except String) FloatArray where
  narrow rows w c₀ k x := pure (narrowArr rows w c₀ k x)
  concat rows a b x y := pure (concatArr rows a b x y)
  transpose r c x := pure (transposeArr r c x)
  ropeWith rows n heads hd cs sn il x := do
    let half := hd / 2
    let byRow (t : FloatArray) := Id.run do
      let mut out := FloatArray.emptyWithCapacity (rows * half)
      for r in [0:rows] do
        for i in [0:half] do out := out.push t[(r % n) * half + i]!
      return out
    let x := if il then deinterleave rows heads hd x else x
    launch (Decoder.rope 16 half)
      [("x", ← matOf rows (heads * hd) x), ("c", ← matOf rows half (byRow cs)),
       ("s", ← matOf rows half (byRow sn)), ("out", Mat.zeros rows (heads * hd))] "out"
  attentionQK batch n nh nkv dk dv scale q k v := do
    let group := nh / nkv
    let kern := Decoder.causalAttention 16 16 (Kernels.blockFor dk) (Kernels.blockFor dv)
    let mask ← matOf n n (causalMask n)
    let mut out := ⟨Array.replicate (batch * n * nh * dv) 0⟩
    for b in [0:batch] do
      for h in [0:nh] do
        let qh := cut q (nh * dk) (b * n) n (h * dk) dk
        let kh := cut k (nkv * dk) (b * n) n (h / group * dk) dk
        let vh := cut v (nkv * dv) (b * n) n (h / group * dv) dv
        let o ← launch kern
          [("q", ← matOf n dk qh), ("k", ← matOf n dk kh), ("v", ← matOf n dv vh), ("mask", mask),
           ("out", Mat.zeros n dv)] "out" [("scale", scale)]
        out := paste out (nh * dv) (b * n) (h * dv) n dv o
    return out
  moeDs c rows h router bias gate up down sg su sd := do
    let d := c.dModel
    let E := c.experts
    let logits ← launch (Kernels.linear 16 16 16)
      [("x", ← matOf rows d h), ("w", ← matOf E d router), ("out", Mat.zeros rows E)] "out"
    let sel := (Array.range rows).map (Mla.routeDs c bias logits)
    let x := Moe.rowsOf d rows h
    let mut ys : Array (List FloatArray) := #[]
    for e in [0:E] do
      let rs := Moe.routedTo sel e
      if rs.isEmpty then ys := ys.push []; continue
      let y ← expertLaunch rs.length d c.moeFfn (gate.getD e .empty) (up.getD e .empty) (down.getD e .empty)
        (Moe.ofRows (rs.map (x.getD · .empty)).toArray)
      ys := ys.push (Moe.rowsOf d rs.length y).toList
    let routed := Moe.dispatch Moe.addRow Moe.scaleRow E sel (fun e _ => ys.getD e [])
      (Array.replicate rows (zeros d))
    let shared ← expertLaunch rows d (c.moeFfn * c.nShared) sg su sd h
    let out ← Ops.add (Moe.ofRows routed) shared
    return (out, logits)

end LMProof.Tile
