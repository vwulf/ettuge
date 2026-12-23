import LMProof.Ops
import LMProof.MlaLower
import LMProof.BertLower
import LMProof.VitLower
import LMProof.MambaLower
import LMProof.Qwen35Lower
import LMProof.DitLower
import LMProof.FnoLower
import LMProof.EgnnLower
import LMProof.EvoformerLower
import TorchProof

/-!
# lmproof's decoder on libtorch

An instance of `LMProof.Lower.Ops IO Tensor`: each operation of the A1 decoder
as libtorch calls through torchproof, in Float64 on the CPU (or Float32 on
another device, by `Placement`):

* `embed`: `embedding(E, ids)`; `linear`: `F.linear`; `rmsnorm`: torch's
  `rms_norm`;
* `rope`: the rows viewed as `[batch, n, heads, hd]`, the two halves of each
  head rotated by `cos` and `sin` tables (computed in Lean, `ropeTables`) and
  joined with `cat`, as Hugging Face's `rotate_half`;
* `attention`: queries and keys as `[batch, heads, n, hd]`, key/value heads
  repeated `nh / nkv` times (`repeat_interleave`), `q kᵀ / √hd`, the upper
  triangle masked to `-∞`, `softmax`, `@ v`;
* `swiglu`: `silu(g) * u`; `crossEntropy`: `cross_entropy` with mean reduction;
* `moe`: as Hugging Face's Mixtral: `softmax` of the router logits, `topk`,
  renormalised; then for each expert, `index_select` of its rows, the SwiGLU,
  times the rows' weights, `index_add` into the output. Which rows go to which
  expert is read back from `topk`'s indices; the weights stay in the graph;
* MLA (A4, `Lower.MlaOps`): `narrow`, `cat`, `transpose`, RoPE from given
  tables (interleaved pairs by `select` of a `[…, half, 2]` view), attention
  with its own key and value widths and scale; DeepSeek's MoE as Hugging Face
  routes it (`moeDsLayer`);
* BERT (A5, `Lower.EncOps`): bias by broadcast `add`, `layer_norm`, `gelu`
  (erf), attention with no mask;
* ViT (A6, `Lower.VitOps`): `cat` of rows, `reshape`; patchify is `embedding` (a gather).
* Mamba (A8, `Lower.MambaOps`): grouped `conv1d`, a doubling selective scan.
* Gated DeltaNet (A9, `Lower.DeltaOps`): `rsqrt` of summed squares; the rule
  as a doubling scan of affine steps, batched `matmul`s of `dk × dk` and
  `dk × dv` matrices (`gatedDelta`).

Every result keeps torch's autograd graph, so `backward` on the loss gives
gradients for any leaf that requires them.
-/

namespace LMProof.Torch

open TorchProof LMProof.Lower

/-- at::ScalarType codes beyond torchproof's `Kind`. -/
def int64Code : Int32 := 4
def boolCode : Int32 := 11

/-- Load a Float64 array with a shape. -/
def ofArr (a : FloatArray) (shape : Array Nat) : IO Tensor :=
  Tensor.ofFloatArray a (shape.map (·.toUInt64))

/-- Token ids as an int64 tensor. -/
def ofIds (ids : Array Nat) : IO Tensor := do
  (← ofArr ⟨ids.map (·.toFloat)⟩ #[ids.size]).toKind int64Code

def i64 (n : Nat) : Int64 := n.toInt64

/-- An expert's weights, or an error. -/
def expert (w1 w3 w2 : Array Tensor) (e : Nat) : IO (Tensor × Tensor × Tensor) :=
  match w1[e]?, w3[e]?, w2[e]? with
  | some a, some b, some c => pure (a, b, c)
  | _, _, _ => throw (IO.userError s!"no weights for expert {e}")

/-- Routed experts as Hugging Face runs them: for each expert, the rows routed to
it (slot-major, as `torch.where`), `index_select`, the SwiGLU, times the rows'
weights `wts` (`rows · k`, in the graph), `index_add` into `out`. `chosen` is
`topk`'s indices, read back. -/
def runExperts (rows E k : Nat) (h wts : Tensor) (chosen : FloatArray) (w1 w3 w2 : Array Tensor)
    (out : Tensor) : IO Tensor := do
  let mut out := out
  for e in [0:E] do
    let mut toks := #[]
    let mut slots := #[]
    for j in [0:k] do
      for r in [0:rows] do
        if chosen[r * k + j]!.toUInt64.toNat == e then
          toks := toks.push r
          slots := slots.push (r * k + j)
    if toks.isEmpty then continue
    let (a, b, c) ← expert w1 w3 w2 e
    let ti ← ofIds toks
    let x ← Ops.index_select h 0 ti
    let y ← Tensor.linear (← Tensor.mul (← Ops.silu (← Tensor.linear x a)) (← Tensor.linear x b)) c
    let ws ← Ops.reshape (← Ops.index_select wts 0 (← ofIds slots)) #[i64 toks.size, 1]
    out ← Ops.index_add out 0 ti (← Tensor.mul y ws)
  return out

/-- The MoE layer (see the module doc). -/
def moeLayer (rows E k : Nat) (h router : Tensor) (w1 w3 w2 : Array Tensor) : IO (Tensor × Tensor) := do
  let logits ← Tensor.linear h router
  let probs ← Ops.softmax logits 1 (-1)
  let (vals, idx) ← Ops.topk probs (i64 k) 1 true true
  let wts ← Ops.div vals (← Ops.sum_dim_intlist vals (some #[1]) true (-1))
  let wts ← Ops.reshape wts #[i64 (rows * k)]
  let chosen ← (← idx.toKind 7).toFloatArray
  return (← runExperts rows E k h wts chosen w1 w3 w2 (← Ops.zeros_like h), logits)

instance ops : Ops IO Tensor where
  embed _ ids E := do Ops.embedding E (← ofIds ids) (-1) false false
  linear _ _ _ W x := Tensor.linear x W
  rmsnorm eps _ d x w := Ops.rms_norm x #[i64 d] (some w) (some eps)
  rope theta rows n heads hd x := do
    let half := hd / 2
    let (cs, sn) := LMProof.Model.ropeTables theta n hd
    let c ← ofArr cs #[1, n, 1, half]
    let s ← ofArr sn #[1, n, 1, half]
    let x ← Ops.reshape x #[i64 (rows / n), i64 n, i64 heads, i64 hd]
    let x1 ← Ops.narrow x 3 0 (i64 half)
    let x2 ← Ops.narrow x 3 (i64 half) (i64 half)
    let y1 ← Tensor.sub (← Tensor.mul x1 c) (← Tensor.mul x2 s)
    let y2 ← Tensor.add (← Tensor.mul x2 c) (← Tensor.mul x1 s)
    Ops.reshape (← Ops.cat #[y1, y2] 3) #[i64 rows, i64 (heads * hd)]
  attention batch n nh nkv hd q k v := do
    let heads (t : Tensor) (h : Nat) : IO Tensor := do
      Ops.transpose (← Ops.reshape t #[i64 batch, i64 n, i64 h, i64 hd]) 1 2
    let q ← heads q nh
    let k ← Ops.repeat_interleave_self_int (← heads k nkv) (i64 (nh / nkv)) (some 1) none
    let v ← Ops.repeat_interleave_self_int (← heads v nkv) (i64 (nh / nkv)) (some 1) none
    let s ← Tensor.mulScalar (← Tensor.matmul q (← Ops.transpose k 2 3)) (1 / Float.sqrt hd.toFloat)
    let mask ← (← ofArr ⟨(Array.range (n * n)).map fun j => if j % n > j / n then 1 else 0⟩ #[n, n]).toKind boolCode
    let s ← Ops.masked_fill s mask (-1.0 / 0.0)
    let p ← Tensor.softmax s (-1)
    let o ← Ops.contiguous (← Ops.transpose (← Tensor.matmul p v) 1 2)
    Ops.reshape o #[i64 (batch * n), i64 (nh * hd)]
  swiglu g u := do Tensor.mul (← Ops.silu g) u
  add a b := Tensor.add a b
  scale k x := Tensor.mulScalar x k
  crossEntropy _ _ targets l := do
    Ops.reshape (← Ops.cross_entropy_loss l (← ofIds targets) none 1 (-100) 0.0) #[1]
  moe rows _ _ E k h router w1 w3 w2 := moeLayer rows E k h router w1 w3 w2

/-- Every parameter as a Float64 tensor of its shape, requiring gradients if
asked. -/
def params (c : LMProof.Model.Config) (ps : Array FloatArray) (grad := false) : IO (Array Tensor) :=
  (c.specs.zip ps).mapM fun ((_, shape), a) => do
    let t ← ofArr a shape.toArray
    if grad then t.setRequiresGrad true else pure t

/-! ## MLA (A4) -/

/-- DeepSeek's MoE as Hugging Face's `DeepseekV3TopkRouter` and `DeepseekV3MoE`:
`sigmoid`, the bias added for choosing, group scores from `topk(2)`, the kept
groups' mask by `scatter`, `masked_fill`, `topk`, `gather` of the unbiased
scores, renormalised and scaled; then the experts and the shared expert. -/
def moeDsLayer (c : LMProof.Mla.Config) (rows : Nat) (h router bias : Tensor) (gate up down : Array Tensor)
    (sg su sd : Tensor) : IO (Tensor × Tensor) := do
  let E := c.experts
  let G := c.nGroup
  let logits ← Tensor.linear h router
  let scores ← Ops.sigmoid logits
  let choice ← Tensor.add scores (← Ops.reshape bias #[1, i64 E])
  let (top2, _) ← Ops.topk (← Ops.reshape choice #[i64 rows, i64 G, i64 (E / G)]) 2 (-1) true true
  let gs ← Ops.sum_dim_intlist top2 (some #[-1]) false (-1)
  let (_, gi) ← Ops.topk gs (i64 c.topKGroup) (-1) true true
  -- 1 for a dropped group, 0 for a kept one.
  let dropped ← Ops.scatter_value (← Ops.ones_like gs) 1 gi 0
  let dropE ← Ops.reshape (← Ops.expand (← Ops.unsqueeze dropped (-1)) #[i64 rows, i64 G, i64 (E / G)] false)
    #[i64 rows, i64 E]
  let masked ← Ops.masked_fill choice (← dropE.toKind boolCode) (-1.0 / 0.0)
  let (_, idx) ← Ops.topk masked (i64 c.topK) (-1) true true
  let w ← Ops.gather scores 1 idx false
  let w ← if c.normTopK then do
      Ops.div w (← Tensor.add (← Ops.sum_dim_intlist w (some #[1]) true (-1)) (← ofArr ⟨#[1e-20]⟩ #[1]))
    else pure w
  let wts ← Ops.reshape (← Tensor.mulScalar w c.routedScale) #[i64 (rows * c.topK)]
  let chosen ← (← idx.toKind 7).toFloatArray
  let routed ← runExperts rows E c.topK h wts chosen gate up down (← Ops.zeros_like h)
  let shared ← Tensor.linear (← Tensor.mul (← Ops.silu (← Tensor.linear h sg)) (← Tensor.linear h su)) sd
  return (← Tensor.add routed shared, logits)

/-- MLA's extra operations (`Lower.MlaOps`) on libtorch. -/
instance mlaOps : MlaOps IO Tensor where
  narrow _ _ c₀ k x := Ops.narrow x 1 (i64 c₀) (i64 k)
  concat _ _ _ x y := Ops.cat #[x, y] 1
  transpose _ _ x := do Ops.contiguous (← Ops.transpose x 0 1)
  ropeWith rows n heads hd cs sn il x := do
    let half := hd / 2
    let c ← ofArr cs #[1, n, 1, half]
    let s ← ofArr sn #[1, n, 1, half]
    let (x1, x2) ← if il then do
        let x5 ← Ops.reshape x #[i64 (rows / n), i64 n, i64 heads, i64 half, 2]
        pure (← Ops.select x5 4 0, ← Ops.select x5 4 1)
      else do
        let x4 ← Ops.reshape x #[i64 (rows / n), i64 n, i64 heads, i64 hd]
        pure (← Ops.narrow x4 3 0 (i64 half), ← Ops.narrow x4 3 (i64 half) (i64 half))
    let y1 ← Tensor.sub (← Tensor.mul x1 c) (← Tensor.mul x2 s)
    let y2 ← Tensor.add (← Tensor.mul x2 c) (← Tensor.mul x1 s)
    Ops.reshape (← Ops.cat #[y1, y2] 3) #[i64 rows, i64 (heads * hd)]
  attentionQK batch n nh nkv dk dv scale q k v := do
    let heads (t : Tensor) (h d : Nat) : IO Tensor := do
      Ops.transpose (← Ops.reshape t #[i64 batch, i64 n, i64 h, i64 d]) 1 2
    let q ← heads q nh dk
    let k ← Ops.repeat_interleave_self_int (← heads k nkv dk) (i64 (nh / nkv)) (some 1) none
    let v ← Ops.repeat_interleave_self_int (← heads v nkv dv) (i64 (nh / nkv)) (some 1) none
    let s ← Tensor.mulScalar (← Tensor.matmul q (← Ops.transpose k 2 3)) scale
    let mask ← (← ofArr ⟨(Array.range (n * n)).map fun j => if j % n > j / n then 1 else 0⟩ #[n, n]).toKind boolCode
    let p ← Tensor.softmax (← Ops.masked_fill s mask (-1.0 / 0.0)) (-1)
    let o ← Ops.contiguous (← Ops.transpose (← Tensor.matmul p v) 1 2)
    Ops.reshape o #[i64 (batch * n), i64 (nh * dv)]
  moeDs c rows h router bias gate up down sg su sd := moeDsLayer c rows h router bias gate up down sg su sd

/-! ## BERT (A5) -/

/-- An encoder's extra operations (`Lower.EncOps`) on libtorch: broadcast `add`
for the bias, `layer_norm`, `gelu` (erf), and attention with no mask. -/
instance encOps : EncOps IO Tensor where
  bias _ _ x b := Tensor.add x b
  layerNorm eps _ d x w b := Ops.layer_norm x #[i64 d] (some w) (some b) eps false
  gelu x := Ops.gelu x "none"
  attentionBi batch n nh hd q k v := do
    let heads (t : Tensor) : IO Tensor := do
      Ops.transpose (← Ops.reshape t #[i64 batch, i64 n, i64 nh, i64 hd]) 1 2
    let s ← Tensor.mulScalar (← Tensor.matmul (← heads q) (← Ops.transpose (← heads k) 2 3))
      (1 / Float.sqrt hd.toFloat)
    let p ← Tensor.softmax s (-1)
    let o ← Ops.contiguous (← Ops.transpose (← Tensor.matmul p (← heads v)) 1 2)
    Ops.reshape o #[i64 (batch * n), i64 (nh * hd)]

/-! ## ViT (A6) -/

/-- `Lower.VitOps`: stacking rows is `cat` along dimension 0, a view is `reshape`. -/
instance vitOps : VitOps IO Tensor where
  catRows _ _ _ a b := Ops.cat #[a, b] 0
  view rows cols x := Ops.reshape x #[i64 rows, i64 cols]

/-! ## Mamba (A8) -/

/-- The selective scan on libtorch, over the whole `n × di × N` state at once:
the steps `a = exp(dt ⊗ A)`, `b = (dt ⊙ u) ⊗ B`, then a log-depth doubling
scan along time (each round composes every step with the one `s` back,
`s = 1, 2, 4, …`), then `Σ_s C ⊙ h + D ⊙ u`. -/
def selectiveScan (n di N : Nat) (u dt aLog B C D : Tensor) : IO Tensor := do
  let A ← Tensor.mulScalar (← Ops.exp aLog) (-1)
  let mut a ← Ops.exp (← Tensor.mul (← Ops.unsqueeze dt 2) A)
  let mut b ← Tensor.mul (← Ops.unsqueeze (← Tensor.mul dt u) 2) (← Ops.unsqueeze B 1)
  let mut s := 1
  while s < n do
    let ones ← ofArr ⟨Array.replicate (s * di * N) 1⟩ #[s, di, N]
    let zs ← ofArr ⟨Array.replicate (s * di * N) 0⟩ #[s, di, N]
    let aBack ← Ops.cat #[ones, ← Ops.narrow a 0 0 (i64 (n - s))] 0
    let bBack ← Ops.cat #[zs, ← Ops.narrow b 0 0 (i64 (n - s))] 0
    b ← Tensor.add (← Tensor.mul a bBack) b
    a ← Tensor.mul a aBack
    s := 2 * s
  let y ← Ops.einsum "tcs,ts->tc" #[b, C] none
  Tensor.add y (← Tensor.mul u D)

/-- `Lower.MambaOps` on libtorch: `conv1d` with `groups = di` and `K − 1` of
padding (the first `n` outputs are the causal ones), `silu`, `softplus`
(threshold 20, as Hugging Face's), and `selectiveScan`. -/
instance mambaOps : MambaOps IO Tensor where
  conv n di K x w b := do
    let inp ← Ops.unsqueeze (← Ops.transpose x 0 1) 0
    let o ← Ops.conv1d inp (← Ops.reshape w #[i64 di, 1, i64 K]) (some b) #[1] #[i64 (K - 1)] #[1] (i64 di)
    Ops.contiguous (← Ops.transpose (← Ops.select (← Ops.narrow o 2 0 (i64 n)) 0 0) 0 1)
  silu x := Ops.silu x
  softplus x := Ops.softplus x
  scan n di N u dt aLog B C D := selectiveScan n di N u dt aLog B C D

/-! ## Gated DeltaNet (A9) -/

/-- The gated delta rule on libtorch, every value head at once: each token's
step `S ↦ A S + B` with `A = e^g (I − β k kᵀ)` (`[vH, n, dk, dk]`) and
`B = β k vᵀ` (`[vH, n, dk, dv]`), then a log-depth doubling scan along time
(each round composes every step with the one `s` back: `A ← A · A₋ₛ`,
`B ← A · B₋ₛ + B`), so `B` ends as each token's state from zero; then
`o = Sᵀ q`. -/
def gatedDelta (n kH vH dk dv : Nat) (q k v a b aLog dtB : Tensor) : IO Tensor := do
  let rep := vH / kH
  let heads (t : Tensor) (h d : Nat) : IO Tensor := Ops.reshape t #[i64 n, i64 h, i64 d]
  let q ← Ops.repeat_interleave_self_int (← heads q kH dk) (i64 rep) (some 1) none
  let k ← Ops.repeat_interleave_self_int (← heads k kH dk) (i64 rep) (some 1) none
  let v ← heads v vH dv
  let g ← Tensor.mul (← Tensor.mulScalar (← Ops.exp aLog) (-1)) (← Ops.softplus (← Tensor.add a dtB))
  let beta ← Ops.sigmoid b
  -- `[vH, n, 1, 1]` views of the per-token scalars.
  let col (t : Tensor) : IO Tensor := do
    Ops.reshape (← Ops.contiguous (← Ops.transpose t 0 1)) #[i64 vH, i64 n, 1, 1]
  let eye : FloatArray := ⟨(Array.range (dk * dk)).map fun i => if i / dk == i % dk then 1 else 0⟩
  let I ← ofArr eye #[1, 1, dk, dk]
  let kk ← Ops.einsum "thi,thl->htil" #[k, k] none
  let mut A ← Tensor.mul (← col (← Ops.exp g)) (← Tensor.sub I (← Tensor.mul (← col beta) kk))
  let mut B ← Tensor.mul (← col beta) (← Ops.einsum "thi,thj->htij" #[k, v] none)
  let mut s := 1
  while s < n do
    let ones ← ofArr ⟨(Array.range (vH * s)).foldl (fun acc _ => acc ++ eye.data) #[]⟩ #[vH, s, dk, dk]
    let zs ← ofArr ⟨Array.replicate (vH * s * dk * dv) 0⟩ #[vH, s, dk, dv]
    let aBack ← Ops.cat #[ones, ← Ops.narrow A 1 0 (i64 (n - s))] 1
    let bBack ← Ops.cat #[zs, ← Ops.narrow B 1 0 (i64 (n - s))] 1
    B ← Tensor.add (← Tensor.matmul A bBack) B
    A ← Tensor.matmul A aBack
    s := 2 * s
  let o ← Ops.einsum "htij,thi->thj" #[B, q] none
  Ops.reshape (← Ops.contiguous o) #[i64 n, i64 (vH * dv)]

/-- `Lower.DeltaOps` on libtorch. -/
instance deltaOps : DeltaOps IO Tensor where
  l2norm _ _ x := do
    let ss ← Ops.sum_dim_intlist (← Ops.square x) (some #[1]) true (-1)
    let eps ← ofArr ⟨#[1e-6]⟩ #[1]
    Tensor.mul x (← Ops.rsqrt (← Tensor.add ss eps))
  sigmoidMul x g := do Tensor.mul x (← Ops.sigmoid g)
  delta n kH vH dk dv q k v a b aLog dtB := gatedDelta n kH vH dk dv q k v a b aLog dtB

/-! ## Stable Diffusion 3's transformer (A10) -/

/-- `Lower.DitOps` on libtorch: `layer_norm` with no weights then
`· (1 + scale) + shift` by broadcasting, the gated residual by broadcasting,
and `gelu(approximate="tanh")`. -/
instance ditOps : DitOps IO Tensor where
  modulate _ d x s sh := do
    let ln ← Ops.layer_norm x #[i64 d] none none 1e-6 false
    Tensor.add (← Tensor.mul ln (← Ops.add_scalar s 1)) sh
  gated _ _ x g y := do Tensor.add x (← Tensor.mul g y)
  geluTanh x := Ops.gelu x "tanh"

/-- A DiT's weights as Float64 tensors in `Lower.ditSpecs` shapes, requiring
gradients if asked. -/
def ditParams (c : LMProof.Dit.Config) (w : String → FloatArray) (grad := false) :
    IO (Std.HashMap String Tensor) := do
  let mut ts : Std.HashMap String Tensor := {}
  for (nm, shape) in ditSpecs c do
    let t ← ofArr (w nm) shape.toArray
    ts := ts.insert nm (← if grad then t.setRequiresGrad true else pure t)
  return ts

/-- `Lower.forwardDit` on libtorch for a square `H × H` latent and host inputs:
the latent as `(C·H·H/p) × p`, the timestep's embedding made on the host. -/
def ditVelocity (c : LMProof.Dit.Config) (ts : Std.HashMap String Tensor) (H : Nat) (x : FloatArray) (t : Float)
    (ctx pooled : FloatArray) : IO Tensor := do
  let z ← ofArr ⟨#[0]⟩ #[1]
  let m := ctx.size / c.jointDim
  Lower.forwardDit c (fun nm => ts.getD nm z) H H m (← ofArr x #[c.inC * H * (H / c.patch), c.patch])
    (← ofArr (LMProof.Dit.timestepEmb t) #[1, 256]) (← ofArr ctx #[m, c.jointDim]) (← ofArr pooled #[1, c.pooledDim])

/-! ## The Fourier neural operator (A11) -/

/-- Complex zeros of a shape (float64 zeros viewed as complex). -/
def czeros (shape : Array Nat) : IO Tensor := do
  let n := shape.foldl (· * ·) 1
  Ops.view_as_complex (← ofArr ⟨Array.replicate (2 * n) 0⟩ (shape.push 2))

/-- neuraloperator's spectral convolution on libtorch: `rfftn` over the grid
(`norm="forward"`), the kept rows (frequencies `−m₁/2 … m₁/2 − 1`) by
`index_select` and columns by `narrow`, the complex contraction by `einsum`,
the spectrum rebuilt with zeros by `cat`, and `irfftn`. -/
def spectralConv (Ci Co N M m1 kc : Nat) (w x : Tensor) : IO Tensor := do
  let g ← Ops.reshape (← Ops.contiguous (← Ops.transpose x 0 1)) #[1, i64 Ci, i64 N, i64 M]
  let f ← Ops.fft_rfftn g none (some #[2, 3]) "forward"
  let rows ← ofIds ((Array.range m1).map (LMProof.Fno.rowFreq m1 N))
  let X ← Ops.narrow (← Ops.index_select f 2 rows) 3 0 (i64 kc)
  let wc ← Ops.view_as_complex (← Ops.contiguous w)
  let Y ← Ops.einsum "bixy,ioxy->boxy" #[X, wc] none
  let h := m1 / 2
  let full ← Ops.cat #[← Ops.narrow Y 2 (i64 h) (i64 (m1 - h)), ← czeros #[1, Co, N - m1, kc],
    ← Ops.narrow Y 2 0 (i64 h)] 2
  let full ← Ops.cat #[full, ← czeros #[1, Co, N, M / 2 + 1 - kc]] 3
  let y ← Ops.fft_irfftn full (some #[i64 N, i64 M]) (some #[2, 3]) "forward"
  Ops.contiguous (← Ops.transpose (← Ops.reshape y #[i64 Co, i64 (N * M)]) 0 1)

instance fnoOps : FnoOps IO Tensor where
  spectral Ci Co N M m1 kc w x := spectralConv Ci Co N M m1 kc w x

/-! ## The VN-EGNN (A12) -/

/-- `torch_geometric`'s graph-mode `LayerNorm`, `scatter` as `index_add` and
a count of each destination's edges, `CoorsNorm` with `clamp_min`. -/
instance egnnOps : EgnnOps IO Tensor where
  graphNorm _ x w b := do
    let c ← Ops.sub x (← Ops.mean x (-1))
    let sd ← Ops.add_scalar (← Ops.std_correction c none 0 false) 1e-5
    Tensor.add (← Ops.mul (← Ops.div c sd) w) b
  rowNorm _ _ x := do
    Ops.sqrt (← Ops.sum_dim_intlist (← Ops.mul x x) (some #[1]) true (-1))
  coors _ dir dist w scale := do
    Ops.mul (← Ops.mul (← Ops.div dir (← Ops.clamp_min dist 1e-8)) scale) w
  scatterMean Nd F dst x := do
    let idx ← ofIds dst
    let sum ← Ops.index_add (← ofArr ⟨Array.replicate (Nd * F) 0⟩ #[Nd, F]) 0 idx x
    let deg ← Ops.index_add (← ofArr ⟨Array.replicate Nd 0⟩ #[Nd, 1]) 0 idx
      (← ofArr ⟨Array.replicate dst.size 1⟩ #[dst.size, 1])
    Ops.div sum (← Ops.clamp_min deg 1)

/-- `Lower.forwardEgnn` on libtorch. -/
def egnnForward (ws : Array (String × List Nat × FloatArray)) (na nv : Nat) (xa pa xv pv : FloatArray)
    (aa : LMProof.Egnn.Edges) : IO LMProof.Egnn.Out := do
  let mut ts : Std.HashMap String Tensor := {}
  for (nm, shape, v) in ws do ts := ts.insert nm (← ofArr v shape.toArray)
  let z ← ofArr ⟨#[0]⟩ #[1]
  let c := LMProof.Egnn.apholo
  let o ← Lower.forwardEgnn c (fun nm => ts.getD nm z) na nv (← ofArr xa #[na, c.inputC]) (← ofArr pa #[na, 3])
    (← ofArr xv #[nv, c.inputC]) (← ofArr pv #[nv, 3]) aa
  return { segmentation := ← o.segmentation.toFloatArray, posV := ← o.posV.toFloatArray,
           xV := ← o.xV.toFloatArray, confidence := ← o.confidence.toFloatArray }

/-! ## The Evoformer block (A13) -/

/-- Attention batched as `[G, H, n, D]` with `matmul` and the bias as
`[H, n, n]` broadcast; the triangle product as a batched `matmul` over the
channels. -/
instance evoOps : EvoOps IO Tensor where
  mul a b := Ops.mul a b
  relu x := Ops.relu x
  attendBias G n H D scale q k v bias := do
    let heads (t : Tensor) : IO Tensor := do
      Ops.permute (← Ops.reshape t #[i64 G, i64 n, i64 H, i64 D]) #[0, 2, 1, 3]
    let qh ← Ops.mul_scalar (← heads q) scale
    let kt ← Ops.transpose (← heads k) 2 3
    let b ← Ops.permute (← Ops.reshape bias #[i64 n, i64 n, i64 H]) #[2, 0, 1]
    let p ← Tensor.softmax (← Tensor.add (← Ops.matmul qh kt) b) (-1)
    let o ← Ops.permute (← Ops.matmul p (← heads v)) #[0, 2, 1, 3]
    Ops.reshape (← Ops.contiguous o) #[i64 (G * n), i64 (H * D)]
  triProduct n C outgoing a b := do
    let ch (t : Tensor) : IO Tensor := do
      Ops.permute (← Ops.reshape t #[i64 n, i64 n, i64 C]) #[2, 0, 1]
    let (x, y) ← if outgoing then pure (← ch a, ← Ops.transpose (← ch b) 1 2)
      else pure (← Ops.transpose (← ch a) 1 2, ← ch b)
    let p ← Ops.permute (← Ops.matmul x y) #[1, 2, 0]
    Ops.reshape (← Ops.contiguous p) #[i64 (n * n), i64 C]

/-- `Lower.blockEvo` on libtorch. -/
def evoForward (ws : Array (String × List Nat × FloatArray)) (n : Nat) (s z : FloatArray) : IO (FloatArray × FloatArray) := do
  let mut ts : Std.HashMap String Tensor := {}
  for (nm, shape, v) in ws do ts := ts.insert nm (← ofArr v shape.toArray)
  let zero ← ofArr ⟨#[0]⟩ #[1]
  let c := LMProof.Evoformer.esmfold
  let (s2, z2) ← Lower.blockEvo c (fun nm => ts.getD nm zero) n (← ofArr s #[n, c.seqDim]) (← ofArr z #[n * n, c.pairDim])
  return (← s2.toFloatArray, ← z2.toFloatArray)

end LMProof.Torch
