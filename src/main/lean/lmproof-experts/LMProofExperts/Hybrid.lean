import LMProofExperts.Packed
import LMProof.Qwen35

/-!
# The two kinds of attention in Qwen's mixtures

Qwen3.5 and Qwen3.6 mix their tokens by the gated delta rule in three layers of four, and by gated softmax attention in
the fourth (`LMProof.Qwen35`). Here are both for weights as the file has them, and for a text that comes in pieces.

What a layer remembers of the text so far is two arrays, as for ordinary attention:

* gated attention: its keys and its values;
* the delta rule: the last `convK - 1` inputs of its convolution, and a `dk × dv` matrix for each value head. These
  do not grow. Both are empty before the first token, which stands for zeros.

`convRows` and `deltaRows` are run by `c/experts_math.c`, which does the same operations in the same order. That is
tested, and so is that a whole text through these is `Qwen35.deltaMixer` and `Qwen35.attnMixer`, bit for bit. Core Lean only.
-/

namespace LMProofExperts

open LMProof LMProof.Model
open LMProofKv (Fast.appendRow Fast.attendRow)
open LMProofKv.Batch (cut)

/-- The weights of a layer that mixes by the gated delta rule. -/
structure Delta where
  /-- Queries, keys and values, side by side. -/
  qkv : Packed
  z : Packed
  b : Packed
  a : Packed
  o : Packed
  /-- `convDim × convK` -/
  conv : FloatArray
  aLog : FloatArray
  dtBias : FloatArray
  norm : FloatArray
  deriving Inhabited

/-- A causal convolution, each of `w` columns with its own `K` weights, on `n` rows that follow the `K - 1` rows
`past`. With it, the last `K - 1` rows. -/
@[extern "lmproof_experts_conv"]
def convRows (n w K : @& Nat) (past x weight : @& FloatArray) : FloatArray × FloatArray :=
  let row := fun (t ch : Nat) =>
    if t + 1 < K then past.data.getD (t * w + ch) 0 else x[(t + 1 - K) * w + ch]!
  (ProofFormer.Buffer.ofFn (A := FloatArray) (n * w) fun j =>
      (List.range K).foldl (fun s k => s + weight[j % w * K + k]! * row (j / w + k) (j % w)) 0,
    ProofFormer.Buffer.ofFn (A := FloatArray) ((K - 1) * w) fun j => row (n + j / w) (j % w))

/-- The gated delta rule on `n` rows, one after another, in each of `vHeads` heads (`DeltaNet.deltaStep`); a head of `q` and `k` serves
`rep` heads of `v`. `g` and `beta` are `n × vHeads`. Returns the heads' outputs, and their states after the last row. -/
@[extern "lmproof_experts_delta"]
def deltaRows (n vHeads rep dk dv : @& Nat) (S q k v g beta : @& FloatArray) : FloatArray × FloatArray := Id.run do
  let kd := vHeads / rep * dk
  let size := dk * dv
  let mut states := (Array.range vHeads).map fun h =>
    if S.size == 0 then zeros size else DeltaNet.seg S (h * size) ((h + 1) * size)
  let mut out := FloatArray.emptyWithCapacity (n * vHeads * dv)
  for t in [0:n] do
    for h in [0:vHeads] do
      let at' := t * kd + h / rep * dk
      let (S', o) := DeltaNet.deltaStep dk dv states[h]! (DeltaNet.seg q at' (at' + dk)) (DeltaNet.seg k at' (at' + dk))
        (DeltaNet.seg v ((t * vHeads + h) * dv) ((t * vHeads + h + 1) * dv)) g[t * vHeads + h]! beta[t * vHeads + h]!
      states := states.set! h S'
      for y in o do out := out.push y
  return (out, Moe.ofRows states)

/-- A delta layer's mixer on `n` normalised rows, after a text that left the window `W` and the states `S`. -/
def deltaMix (c : Qwen35.Config) (D : Delta) (n : Nat) (h W S : FloatArray) : FloatArray × FloatArray × FloatArray :=
  let d := c.dModel
  let cd := c.convDim
  let (u, W) := convRows n cd c.convK W (matPacked n cd d h D.qkv) D.conv
  let u := mapArr Model.silu u
  let q := mapArr (· * (1 / Float.sqrt c.dk.toFloat)) (Qwen35.l2normRows (n * c.kHeads) c.dk (Qwen35.cols n cd 0 c.keyDim u))
  let k := Qwen35.l2normRows (n * c.kHeads) c.dk (Qwen35.cols n cd c.keyDim c.keyDim u)
  let v := Qwen35.cols n cd (2 * c.keyDim) c.valueDim u
  let z := matPacked n c.valueDim d h D.z
  let beta := mapArr sigmoid (matPacked n c.vHeads d h D.b)
  let a := matPacked n c.vHeads d h D.a
  let g : FloatArray := ProofFormer.Buffer.ofFn (n * c.vHeads) fun j =>
    -Float.exp D.aLog[j % c.vHeads]! * Mamba.softplus (a[j]! + D.dtBias[j % c.vHeads]!)
  let (o, S) := deltaRows n c.vHeads (c.vHeads / c.kHeads) c.dk c.dv S q k v g beta
  let y := zipArr (fun y z => y * Model.silu z) (rmsnormRows c.eps (n * c.vHeads) c.dv o D.norm).1 z
  (matPacked n d c.valueDim y D.o, W, S)

/-- A gated attention layer's mixer on `n` normalised rows, the first at position `pos`, after a text that left the keys `K`
and the values `V`. `q` gives each head's query and then its gate; the norms are for one head. -/
def gatedMix (c : Qwen35.Config) (q k v o : Packed) (qNorm kNorm : FloatArray) (pos n : Nat) (h K V : FloatArray) :
    FloatArray × FloatArray × FloatArray :=
  let d := c.dModel
  let hd := c.headDim
  let qd := c.nHeads * hd
  let kvd := c.nKv * hd
  let qg := matPacked n (c.nHeads * 2 * hd) d h q
  let half := fun from' => (ProofFormer.Buffer.ofFn (A := FloatArray) (n * qd) fun i => qg[i / hd * (2 * hd) + from' + i % hd]!)
  let norm := fun heads x w => (rmsnormRows c.eps (n * heads) hd x w).1
  let q := Qwen35.partialRope c n c.nHeads (norm c.nHeads (half 0) qNorm) pos
  let K := Fast.appendRow K (Qwen35.partialRope c n c.nKv (norm c.nKv (matPacked n kvd d h k) kNorm) pos)
  let V := Fast.appendRow V (matPacked n kvd d h v)
  let a := (List.range n).foldl (fun a r =>
    Fast.appendRow a (Fast.attendRow c.nHeads c.nKv hd (pos + r + 1) (cut q (r * qd) ((r + 1) * qd)) K V)) .empty
  (matPacked n d qd (zipArr (fun y g => y * sigmoid g) a (half hd)) o, K, V)

end LMProofExperts
