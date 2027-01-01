import LMProofExperts.Files
import LMProofMlx.Net

/-!
# A mixture-of-experts model as one graph of MLX's operations

The model is that of `LMProofExperts.Model` (Mixtral and OLMoE), with weights of 4 or 8 bits as the files have
them and all experts in memory. A token's whole pass, with the choice of the experts, is one graph, so
the CPU does not wait for the GPU between layers. That is also how MLX's own models are written, and the operations
are the same ones as in `mlx_lm`'s `olmoe.py` and `switch_layers.py`.

Every size is in the types. The configuration's own conditions, such as a number of heads that the key heads
divide, are checked once (`Heads`, `Fits`), and so is the room for the text in `Net.forward`.
-/

namespace LMProofMlx

open MlxProof
open LMProofExperts (Config Packed Kind Expert Weights)

private def bad {α : Type} (msg : String) : IO α := throw (.userError msg)

def dtype : Kind → DType
  | .f64 => .f64 | .f32 => .f32 | .bf16 => .bf16 | .f16 => .f16

/-- What a configuration has to be for the experts' shapes to fit. -/
def Fits (c : Config) : Prop := 0 < c.topK ∧ c.topK ≤ c.experts

instance (c : Config) : Decidable (Fits c) := inferInstanceAs (Decidable (_ ∧ _))

/-- The second half of a layer. -/
structure Experts (D : Dev) (t : DType) (c : Config) where
  norm : Arr D t [c.base.dModel]
  router : QMat D t [] c.experts c.base.dModel
  /-- Each has the matrices of all experts. -/
  gate : QMat D t [c.experts] c.base.ffn c.base.dModel
  up : QMat D t [c.experts] c.base.ffn c.base.dModel
  down : QMat D t [c.experts] c.base.dModel c.base.ffn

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

/-! ## The experts' half -/

section
variable {c : Config}

/-- `m` rows, each through the expert that `idx` names. -/
def expertRows {is : List Nat} (B : Experts D t c) (h : Arr D t (is ++ [1, c.base.dModel])) (idx : Arr D .u32 is) (sorted : Bool) :
    Arr D t (is ++ [1, c.base.dModel]) :=
  B.down.gather ((B.gate.gather h idx sorted).silu * B.up.gather h idx sorted) idx sorted

/-- The experts' half on `n` rows. -/
def mixture (F : Fits c) (B : Experts D t c) (n : Nat) (x : Arr D t [n, c.base.dModel]) : Arr D t [n, c.base.dModel] :=
  let d := c.base.dModel
  let k := c.topK
  let h := x.rmsNorm (s := [n]) B.norm c.base.eps
  let p := Arr.softmax (s := [n]) (B.router.apply h)
  let idx := p.topK k F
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

end

/-! ## A whole model -/

/-- Put a model into MLX's memory. `W i e` reads expert `e` of layer `i`. -/
def load (D : Dev) (t : DType) (c : Config) (w : Weights) (W : Nat → Nat → IO Expert) : IO (Net D t c.base) := do
  let b := c.base
  let d := b.dModel
  if h : Heads b ∧ Fits c then
    let vec := fun (x : FloatArray) (n : Nat) => (.ofFloats x [n] : Arr D t [n])
    let one := fun (what : String) (o i : Nat) (P : Packed) => pack (D := D) (t := t) what [] o i #[P]
    let mat := fun (what : String) (o i : Nat) (P : Packed) => Mat.grouped <$> one what o i P
    let mut layers := #[]
    for (B, i) in w.blocks.zipIdx do
      let .attention q k v o qNorm kNorm := B.mixer | bad "only Mixtral and OLMoE are run on MLX"
      if B.shared.isSome then bad "only Mixtral and OLMoE are run on MLX"
      let es ← (Array.range c.experts).mapM (W i)
      let all := fun (what : String) (o i : Nat) (f : Expert → Packed) => pack (D := D) (t := t) what [c.experts] o i (es.map f)
      let experts : Experts D t c := {
        norm := vec B.mlpNorm _, router := ← one "router" _ _ B.router
        gate := ← all "gate" _ _ (·.gate), up := ← all "up" _ _ (·.up), down := ← all "down" _ _ (·.down) }
      layers := layers.push {
        attention := {
          norm := vec B.attnNorm _
          q := ← mat "q" _ _ q, k := ← mat "k" _ _ k, v := ← mat "v" _ _ v, o := ← mat "o" _ _ o
          qkNorm := if c.qkNorm then some (vec qNorm _, vec kNorm _) else none }
        half := mixture h.2 experts }
    if layers.size != b.nLayers then bad s!"{layers.size} layers, expected {b.nLayers}"
    return { heads := h.1, embed := ← mat "embed" b.vocab d w.embed, layers, norm := vec w.norm d, head := ← mat "head" b.vocab d w.head }
  else bad s!"the sizes of this model do not fit together: {repr c}"

/-- The model of a folder with all of its experts. -/
def openExperts (D : Dev) (t : DType) (dir : System.FilePath) : IO ((c : Config) × Net D t c.base) := do
  let M ← LMProofExperts.Model.open dir
  let m ← load D t M.config M.weights fun i e => do
    let some h := M.homes[i]? >>= (·[e]?) | bad s!"there is no expert {e} in layer {i}"
    h.read
  return ⟨M.config, m⟩

end LMProofMlx
