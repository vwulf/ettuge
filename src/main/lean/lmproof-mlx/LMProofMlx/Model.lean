import LMProofExperts.Files
import MlxProof

/-!
# A mixture-of-experts model as one graph of MLX's operations

The model is that of `LMProofExperts.Model` (Mixtral and OLMoE), with weights of 4 or 8 bits as the files have
them and all experts in memory. A token's whole pass, with the choice of the experts, is one graph, so
the CPU does not wait for the GPU between layers. That is also how MLX's own models are written, and the operations
are the same ones as in `mlx_lm`'s `olmoe.py` and `switch_layers.py`.

Every size is in the types. The configuration's own conditions, such as a number of heads that the key heads
divide, are checked once (`Fits`), and so is the room for the text in `forward`.

`t` is what the arithmetic is done in: `f32`, or `f16` or `bf16` as MLX does with most files.
-/

namespace LMProofMlx

open MlxProof
open LMProofExperts (Config Packed Kind Expert Weights)

private def bad {α : Type} (msg : String) : IO α := throw (.userError msg)

def dtype : Kind → DType
  | .f64 => .f64 | .f32 => .f32 | .bf16 => .bf16 | .f16 => .f16

/-- What a configuration has to be for the shapes to fit. -/
structure Fits (c : Config) : Prop where
  heads : c.base.nKv * (c.base.nHeads / c.base.nKv) = c.base.nHeads
  half : c.base.headDim % 2 = 0
  topK : 0 < c.topK ∧ c.topK ≤ c.experts

instance (c : Config) : Decidable (Fits c) :=
  if h : c.base.nKv * (c.base.nHeads / c.base.nKv) = c.base.nHeads ∧ c.base.headDim % 2 = 0 ∧ 0 < c.topK ∧ c.topK ≤ c.experts then
    .isTrue ⟨h.1, h.2.1, h.2.2⟩ else .isFalse fun f => h ⟨f.heads, f.half, f.topK⟩

structure Block (D : Dev) (t : DType) (c : Config) where
  attnNorm : Arr D t [c.base.dModel]
  q : QMat D t [] c.base.qDim c.base.dModel
  k : QMat D t [] c.base.kvDim c.base.dModel
  v : QMat D t [] c.base.kvDim c.base.dModel
  o : QMat D t [] c.base.dModel c.base.qDim
  /-- With `qkNorm`. -/
  qkNorm : Option (Arr D t [c.base.qDim] × Arr D t [c.base.kvDim])
  mlpNorm : Arr D t [c.base.dModel]
  router : QMat D t [] c.experts c.base.dModel
  /-- Each has the matrices of all experts. -/
  gate : QMat D t [c.experts] c.base.ffn c.base.dModel
  up : QMat D t [c.experts] c.base.ffn c.base.dModel
  down : QMat D t [c.experts] c.base.dModel c.base.ffn

structure Model (D : Dev) (t : DType) (c : Config) where
  fits : Fits c
  embed : QMat D t [] c.base.vocab c.base.dModel
  blocks : Array (Block D t c)
  norm : Arr D t [c.base.dModel]
  head : QMat D t [] c.base.vocab c.base.dModel

/-- Keys and values of the tokens so far, a layer after the other, with room for `room` tokens. -/
structure Past (D : Dev) (t : DType) (c : Config) (room : Nat) where
  len : Nat
  kv : Array (Arr D t [c.base.nKv, room, c.base.headDim] × Arr D t [c.base.nKv, room, c.base.headDim])

/-! ## Loading -/

variable {D : Dev} {t : DType}

/-- Matrices of the same size, as one array, or as a matrix alone if `lead` is `[]`. -/
def pack (what : String) (lead : List Nat) (o i : Nat) (ms : Array Packed) : IO (QMat D t lead o i) := do
  if ms.size != numel lead then bad s!"{what}: {ms.size} matrices, expected {numel lead}"
  let some (Packed.grouped G) := (ms[0]? : Option Packed) | bad s!"{what}: MLX's kernels want weights of 4 or 8 bits: make a copy with `lmproof-experts-check --quantize`"
  let (bits, size, kind) := (G.bits, G.size, G.scale.kind)
  let (n, m) := (o * i * bits / 8, o * (i / size) * kind.dtype.bytes)
  let mut codes := ByteArray.emptyWithCapacity (n * ms.size)
  let mut scales := ByteArray.emptyWithCapacity (m * ms.size)
  let mut biases := ByteArray.emptyWithCapacity (m * ms.size)
  for M in ms do
    let .grouped P := M | bad s!"{what}: only some matrices are in groups"
    if P.bits != bits || P.size != size || P.scale.kind != kind || P.bias.kind != kind then bad s!"{what}: groups of different kinds"
    codes := P.bytes.copySlice P.off codes codes.size n
    scales := P.scale.bytes.copySlice P.scale.off scales scales.size m
    biases := P.bias.bytes.copySlice P.bias.off biases biases.size m
  let nums := fun bs => (Arr.ofBytes (D := D) (t := dtype kind) bs 0 (lead ++ [o, i / size])).to t
  let W : QMat D t lead o i := { bits, size, codes := .ofBytes codes 0 _, scales := nums scales, biases := nums biases }
  -- Now, so that the bytes can go, and that a wrong size is found here.
  Raw.eval W.raws false
  return W

/-- Put a model into MLX's memory. `W i e` reads expert `e` of layer `i`. -/
def load (D : Dev) (t : DType) (c : Config) (w : Weights) (W : Nat → Nat → IO Expert) : IO (Model D t c) := do
  let b := c.base
  let d := b.dModel
  if h : Fits c then
    let vec := fun (x : FloatArray) (n : Nat) => (.ofFloats x [n] : Arr D t [n])
    let one := fun (what : String) (o i : Nat) (P : Packed) => pack (D := D) (t := t) what [] o i #[P]
    let mut blocks := #[]
    for (B, i) in w.blocks.zipIdx do
      let es ← (Array.range c.experts).mapM (W i)
      let all := fun (what : String) (o i : Nat) (f : Expert → Packed) => pack (D := D) (t := t) what [c.experts] o i (es.map f)
      blocks := blocks.push {
        attnNorm := vec B.attnNorm _, mlpNorm := vec B.mlpNorm _
        q := ← one "q" _ _ B.q, k := ← one "k" _ _ B.k, v := ← one "v" _ _ B.v, o := ← one "o" _ _ B.o
        qkNorm := if c.qkNorm then some (vec B.qNorm _, vec B.kNorm _) else none
        router := ← one "router" _ _ B.router
        gate := ← all "gate" _ _ (·.gate), up := ← all "up" _ _ (·.up), down := ← all "down" _ _ (·.down) }
    if blocks.size != b.nLayers then bad s!"{blocks.size} layers, expected {b.nLayers}"
    return { fits := h, embed := ← one "embed" b.vocab d w.embed, blocks, norm := vec w.norm d, head := ← one "head" b.vocab d w.head }
  else bad s!"the sizes of this model do not fit together: {repr c}"

/-- The model of a folder with all of its experts. -/
def Model.open (D : Dev) (t : DType) (dir : System.FilePath) : IO ((c : Config) × Model D t c) := do
  let M ← LMProofExperts.Model.open dir
  let m ← load D t M.config M.weights fun i e => do
    let some h := M.homes[i]? >>= (·[e]?) | bad s!"there is no expert {e} in layer {i}"
    h.read
  return ⟨M.config, m⟩

/-! ## A layer -/

section
variable {c : Config} {room : Nat}

open LMProof.Model (Config.qDim Config.kvDim)

/-- The attention half on `n` rows, the first at position `pos`. -/
def attend (F : Fits c) (B : Block D t c) (pos n : Nat) (hn : pos + n ≤ room) (x : Arr D t [n, c.base.dModel])
    (kv : Arr D t [c.base.nKv, room, c.base.headDim] × Arr D t [c.base.nKv, room, c.base.headDim]) :
    Arr D t [n, c.base.dModel] × Arr D t [c.base.nKv, room, c.base.headDim] × Arr D t [c.base.nKv, room, c.base.headDim] :=
  let b := c.base
  let h := x.rmsNorm (s := [n]) B.attnNorm b.eps
  let (q, k) := (B.q.apply h, B.k.apply h)
  let (q, k) := match B.qkNorm with
    | some (qn, kn) => (q.rmsNorm (s := [n]) qn b.eps, k.rmsNorm (s := [n]) kn b.eps)
    | none => (q, k)
  -- Heads first: `[1, heads, n, headDim]`.
  let split := fun (heads : Nat) (x : Arr D t [n, heads * b.headDim]) =>
    ((x.reshape [n, heads, b.headDim]).swap.reshape [1, heads, n, b.headDim] : Arr D t [1, heads, n, b.headDim])
  let q := (split b.nHeads q).rope b.ropeTheta pos
  let k := (split b.nKv k).rope b.ropeTheta pos
  let K := kv.1.update₂ (k.reshape [b.nKv, n, b.headDim]) pos hn
  let V := kv.2.update₂ ((split b.nKv (B.v.apply h)).reshape [b.nKv, n, b.headDim]) pos hn
  let seen := fun (A : Arr D t [b.nKv, room, b.headDim]) =>
    ((A.slice₂ 0 (pos + n) (by omega)).reshape [1, b.nKv, pos + n, b.headDim] : Arr D t [1, b.nKv, pos + n, b.headDim])
  let a := (q.reshape [1, b.nKv * (b.nHeads / b.nKv), n, b.headDim] (by rw [F.heads])).attention (seen K) (seen V)
    (1 / b.headDim.toFloat.sqrt) (causal := n != 1)
  let a : Arr D t [n, b.qDim] := ((a.reshape [b.nHeads, n, b.headDim] (by rw [F.heads]; same_numel)).swap.reshape [n, b.qDim]
    (by simp [Config.qDim, b]))
  (x + B.o.apply a, K, V)

/-- `m` rows, each through the expert that `idx` names. -/
def expertRows {is : List Nat} (B : Block D t c) (h : Arr D t (is ++ [1, c.base.dModel])) (idx : Arr D .u32 is) (sorted : Bool) :
    Arr D t (is ++ [1, c.base.dModel]) :=
  B.down.gather ((B.gate.gather h idx sorted).silu * B.up.gather h idx sorted) idx sorted

/-- The experts' half on `n` rows. -/
def mixture (F : Fits c) (B : Block D t c) (n : Nat) (x : Arr D t [n, c.base.dModel]) : Arr D t [n, c.base.dModel] :=
  let d := c.base.dModel
  let k := c.topK
  let h := x.rmsNorm (s := [n]) B.mlpNorm c.base.eps
  let p := Arr.softmax (s := [n]) (B.router.apply h)
  let idx := p.topK k F.topK
  let w : Arr D t [n, k] := Arr.takeAlong (s := [n]) p idx
  let w : Arr D t [n, k] := if c.normTopK then w / ((Arr.sumLast (s := [n]) w).reshape [n, 1] (by simp)).broadcast [n, k] else w
  let y : Arr D t [n, k, d] :=
    if n * k < 64 then
      (expertRows (is := [n, k]) B ((h.reshape [n, 1, 1, d]).broadcast [n, k, 1, d]) idx false).reshape [n, k, d]
    else
      -- With many rows MLX is faster when those of one expert are neighbours, as in `mlx_lm`.
      let flat : Arr D .u32 [n * k] := idx.reshape [n * k]
      let order := flat.argsort
      let rows : Arr D t [n * k, d] := h.take (order.floorDiv (Arr.ofNats (D := D) #[k] [] |>.broadcast [n * k]))
      let y := expertRows (is := [n * k]) B (rows.reshape [n * k, 1, d]) (flat.take order) true
      ((y.reshape [n * k, d]).take order.argsort).reshape [n, k, d]
  x + (y * (w.reshape [n, k, 1]).broadcast [n, k, d]).sum₂

/-! ## The model -/

def Past.empty (c : Config) (room : Nat) : Past D t c room :=
  { len := 0, kv := (Array.range c.base.nLayers).map fun _ => (.full 0 _, .full 0 _) }

/-- The next `n` tokens of a text: their rows after the last layer, and the past with them. Every id has to be
below `vocab`. Nothing is computed yet. -/
def Model.forward (M : Model D t c) (p : Past D t c room) {n : Nat} (ids : Arr D .u32 [n]) (hn : p.len + n ≤ room) :
    Arr D t [n, c.base.dModel] × Past D t c room := Id.run do
  let mut x := M.embed.rows ids
  let mut out := Array.emptyWithCapacity p.kv.size
  for (B, A) in M.blocks.zip p.kv do
    let (y, A) := attend M.fits B p.len n hn x A
    x := mixture M.fits B n y
    out := out.push A
  return (x, { len := p.len + n, kv := out })

/-- The logits after `n` rows. -/
def Model.logits (M : Model D t c) {n : Nat} (x : Arr D t [n, c.base.dModel]) : Arr D t [n, c.base.vocab] :=
  M.head.apply (x.rmsNorm (s := [n]) M.norm c.base.eps)

/-- `forward` for ids that were not checked. -/
def Model.feed (M : Model D t c) (p : Past D t c room) (ids : Array Nat) :
    IO (Arr D t [ids.size, c.base.dModel] × Past D t c room) := do
  if let some i := ids.find? (· ≥ c.base.vocab) then bad s!"there is no token {i}"
  if h : p.len + ids.size ≤ room then return M.forward p (.ofNats ids _) h
  else bad s!"the text has {p.len + ids.size} tokens, and there is room for {room}"

/-- Feed a prompt in pieces: the logits after its last token. -/
def Model.prefill (M : Model D t c) (room : Nat) (pieces : List (Array Nat)) : IO (Arr D t [1, c.base.vocab] × Past D t c room) := do
  let mut p : Past D t c room := .empty c room
  let mut l : Arr D t [1, c.base.vocab] := .full 0 _
  for ids in pieces do
    let (x, p') ← M.feed p ids
    p := p'
    if h : ids.size - 1 + 1 ≤ ids.size then l := M.logits (x.slice (ids.size - 1) 1 h)
    -- What each piece needs besides the past can go before the next.
    Raw.eval (p.kv.flatMap fun (K, V) => #[K.raw, V.raw]) false
  return (l, p)

/-- Write `count` tokens, the likeliest each time; `l` are the logits so far. With `ahead`, the next token's graph is built
and sent while this one is being computed, since it needs only the place where the token will be. `seen` gets each token
as soon as it is known. -/
def Model.write (M : Model D t c) (count : Nat) (l : Arr D t [1, c.base.vocab]) (p : Past D t c room) (ahead := true)
    (seen : Nat → IO Unit := fun _ => pure ()) : IO (Array Nat) := do
  let mut p := p
  let mut token := Arr.argmax (s := [1]) l
  let mut out := #[]
  evalLater #[token.raw]
  for i in [0:count] do
    if !ahead then token.eval
    let now := token
    if i + 1 < count then
      if h : p.len + 1 ≤ room then
        let (x, p') := M.forward p token h
        p := p'
        token := Arr.argmax (s := [1]) (M.logits x)
        evalLater #[token.raw]
      else bad s!"there is room for only {room} tokens"
    for id in ← now.nats do
      out := out.push id
      seen id
  return out

/-- Continue a prompt, fed in pieces, by `count` tokens. -/
def Model.generate (M : Model D t c) (pieces : List (Array Nat)) (count : Nat) : IO (Array Nat) := do
  let room := (pieces.map (·.size)).sum + count
  let (l, p) ← M.prefill room pieces
  M.write count l p

end

end LMProofMlx
