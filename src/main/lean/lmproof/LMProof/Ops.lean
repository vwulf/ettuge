import LMProof.Kernels
import LMProof.Model

/-!
# The A1 decoder over any tensor backend

`Model.forwardWith` runs the decoder on ProofFormer's tape, and `Decode` runs it
row by row against a KV cache; both over `FloatArray`. To run the same model on
another framework (libtorch through torchproof, XLA through jaxproof), the
decoder is written here once more, against `Ops m T`: the operations it needs on
tensors of type `T`, in a monad `m` (`Id` for plain arrays, `IO` for libtorch,
a tracing state for StableHLO).

`reference` is the instance over `FloatArray`, made of the kernels in
`LMProof.Kernels`, so `forward` over it computes exactly what `Model.logits`
computes, bit for bit (checked by `lmproof-model`). A backend is then checked
against `reference`.

Shapes are passed as numbers, as in the kernels: `rows × width`, row-major.

Core Lean only.
-/

namespace LMProof.Lower

open LMProof.Model

/-- The decoder's operations on tensors `T`, in a monad `m`. -/
class Ops (m : Type → Type) (T : Type) where
  /-- Rows of the `vocab × d` table `E` for `ids`. -/
  embed (d : Nat) (ids : Array Nat) (E : T) : m T
  /-- `x Wᵀ`: `x` is `rows × i`, `W` is `o × i`. -/
  linear (rows o i : Nat) (W x : T) : m T
  /-- RMSNorm of `rows` rows of width `d` with weight `w`. -/
  rmsnorm (eps : Float) (rows d : Nat) (x w : T) : m T
  /-- RoPE with base `theta` on `rows` rows of `heads` heads of width `hd`; row `r`
  is position `r % n`. -/
  rope (theta : Float) (rows n heads hd : Nat) (x : T) : m T
  /-- Causal grouped-query attention over `batch` sequences of length `n`. -/
  attention (batch n nh nkv hd : Nat) (q k v : T) : m T
  /-- `silu(g) ⊙ u`. -/
  swiglu (g u : T) : m T
  add (a b : T) : m T
  /-- `k · x`. -/
  scale (k : Float) (x : T) : m T
  /-- Mean cross-entropy of `rows × vocab` logits against `targets`, as a
  one-entry tensor. -/
  crossEntropy (rows vocab : Nat) (targets : Array Nat) (logits : T) : m T

/-- How the decoder reaches its weights. `proj i p rows o inp x` runs `x`
through projection `p` of layer `i`; a plain model applies its weight, LoRA
adds its adapter. -/
structure Net (m : Type → Type) (T : Type) where
  weight : Param → T
  proj : Nat → Proj → (rows o inp : Nat) → T → m T

/-- A plain model: parameter `p` is `w p`. -/
def Net.plain [Ops m T] (w : Param → T) : Net m T where
  weight := w
  proj i p rows o inp x := Ops.linear rows o inp (w (.proj i p)) x

/-- Low-rank adapters on some projections: `adapter i p = some (A, B)` adds
`scale · (x Aᵀ) Bᵀ` (`A` is `rank × inp`, `B` is `o × rank`), in the order
`LMProof.Lora.weights` computes it. -/
def Net.withAdapters [Monad m] [Ops m T] (base : Net m T) (rank : Nat) (scale : Float)
    (adapter : Nat → Proj → Option (T × T)) : Net m T where
  weight := base.weight
  proj i p rows o inp x := do
    let y ← base.proj i p rows o inp x
    match adapter i p with
    | none => return y
    | some (A, B) =>
      let xa ← Ops.linear rows rank inp A x
      let xb ← Ops.linear rows o rank B xa
      Ops.add y (← Ops.scale scale xb)

/-- The decoder on `batch` sequences of `n` tokens: the `(batch · n) × vocab`
logits. The same steps as `Model.forwardWith`. -/
def forward [Monad m] [Ops m T] (c : Config) (net : Net m T) (batch n : Nat)
    (ids : Array Nat) : m T := do
  let rows := batch * n
  let d := c.dModel
  let mut x ← Ops.embed d ids (net.weight .embed)
  for i in [0:c.nLayers] do
    let h ← Ops.rmsnorm c.eps rows d x (net.weight (.attnNorm i))
    let q ← Ops.rope c.ropeTheta rows n c.nHeads c.headDim (← net.proj i .q rows c.qDim d h)
    let k ← Ops.rope c.ropeTheta rows n c.nKv c.headDim (← net.proj i .k rows c.kvDim d h)
    let v ← net.proj i .v rows c.kvDim d h
    let a ← Ops.attention batch n c.nHeads c.nKv c.headDim q k v
    x ← Ops.add x (← net.proj i .o rows d c.qDim a)
    let h ← Ops.rmsnorm c.eps rows d x (net.weight (.mlpNorm i))
    let m ← Ops.swiglu (← net.proj i .gate rows c.ffn d h) (← net.proj i .up rows c.ffn d h)
    x ← Ops.add x (← net.proj i .down rows d c.ffn m)
  let y ← Ops.rmsnorm c.eps rows d x (net.weight .finalNorm)
  Ops.linear rows c.vocab d (net.weight .head) y

/-- The mean next-token cross-entropy. -/
def loss [Monad m] [Ops m T] (c : Config) (net : Net m T) (batch n : Nat)
    (ids targets : Array Nat) : m T := do
  Ops.crossEntropy (batch * n) c.vocab targets (← forward c net batch n ids)

/-! ## The reference: the kernels over `FloatArray` -/

instance reference : Ops Id FloatArray where
  embed d ids E := embedRows d ids E
  linear rows o i W x := matNT rows o i x W
  rmsnorm eps rows d x w := (rmsnormRows eps rows d x w).1
  rope theta rows n heads hd x := rotate (ropeTables theta n hd) 1 rows n heads hd x
  attention batch n nh nkv hd q k v := (attentionRows batch n nh nkv hd q k v).1
  swiglu := swigluArr
  add := ProofFormer.AD.addArr
  scale k x := Id.run do
    let mut out := FloatArray.emptyWithCapacity x.size
    for v in x do out := out.push (k * v)
    return out
  crossEntropy rows vocab targets l := ⟨#[(crossEntropyRows rows vocab targets l).1]⟩

/-- A model's parameters, in `Config.params` order, as a plain `Net`. -/
def Net.ofParams [Ops m T] (c : Config) (ps : Array T) [Inhabited T] : Net m T :=
  .plain fun p => ps[c.index p]!

end LMProof.Lower
