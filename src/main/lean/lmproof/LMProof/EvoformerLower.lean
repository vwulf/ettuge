import LMProof.Qwen35Lower
import LMProof.MlaLower
import LMProof.Evoformer

/-!
# The Evoformer block over any tensor backend (A13)

`blockEvo` is `Evoformer.block` written once against `Ops` (`linear`, `add`,
`scale`, and `embed` to reorder rows: the transposed pair state, and each
pair's two residues), `EncOps` (`bias`, `layerNorm`), `MlaOps.narrow`,
`DeltaOps.sigmoidMul` for every gate, and four more operations, `EvoOps`:
an entrywise product, ReLU, attention with a bias per head shared by groups
of rows, and the triangle product. `evoWeights` prepares the weights on the
host: the residue attention's fused projection split into `q`, `k`, `v`.
The reference instance is `Evoformer.block` bit for bit
(`lmproof-evoformer`).
-/

namespace LMProof.Lower

open LMProof.Model LMProof.Evoformer

class EvoOps (m : Type → Type) (T : Type) where
  /-- `a ⊙ b`. -/
  mul (a b : T) : m T
  /-- `max(x, 0)`, entrywise. -/
  relu (x : T) : m T
  /-- `G` groups of `n` rows; in each, softmax attention of every row over the
  group's rows, `H` heads of `D`, scores `(q · scale) · k` plus
  `bias[(a·n + b), h]` (`bias` is `(n·n) × H`, the same for every group). -/
  attendBias (G n H D : Nat) (scale : Float) (q k v bias : T) : m T
  /-- `Σ_k a_ik b_jk` (`outgoing`) or `Σ_k a_ki b_kj` on `(n·n) × C`. -/
  triProduct (n C : Nat) (outgoing : Bool) (a b : T) : m T

/-- The weights `blockEvo` reads: `seq_attention.proj.weight` (`3S × S`, rows
head by head, `q`, `k`, `v` within a head) split into
`seq_attention.{q,k,v}.weight` (`S × S` each, head-major). -/
def evoWeights (c : Evoformer.Config) (w : String → FloatArray) : Array (String × List Nat × FloatArray) := Id.run do
  let S := c.seqDim
  let D := c.seqHead
  let mut out := #[]
  for (nm, s) in c.specs do
    if nm == "seq_attention.proj.weight" then
      let W := w nm
      for (o, part) in [(0, "q"), (1, "k"), (2, "v")] do
        out := out.push (s!"seq_attention.{part}.weight", [S, S], ⟨(Array.range (S * S)).map fun t =>
          let r := t / S
          W[((r / D) * 3 * D + o * D + r % D) * S + t % S]!⟩)
    else out := out.push (nm, s, w nm)
  return out

variable [Monad m] [Ops m T] [EncOps m T] [MlaOps m T] [DeltaOps m T] [EvoOps m T]

/-- `x Wᵀ + b` for `nm`. -/
def evoLin (w : String → T) (nm : String) (rows o i : Nat) (x : T) : m T := do
  EncOps.bias rows o (← Ops.linear rows o i (w s!"{nm}.weight") x) (w s!"{nm}.bias")

def evoLn (w : String → T) (nm : String) (rows d : Nat) (x : T) : m T :=
  EncOps.layerNorm Evoformer.eps rows d x (w s!"{nm}.weight") (w s!"{nm}.bias")

def evoMlp (w : String → T) (nm : String) (rows d : Nat) (x : T) : m T := do
  let h ← EvoOps.relu (← evoLin w s!"{nm}.mlp.1" rows (4 * d) d (← evoLn w s!"{nm}.mlp.0" rows d x))
  Ops.add x (← evoLin w s!"{nm}.mlp.3" rows d (4 * d) h)

/-- The rows of the transposed pair state. -/
def pairT (n : Nat) : Array Nat := (Array.range (n * n)).map fun r => (r % n) * n + r / n

def evoTriMul (w : String → T) (nm : String) (n C : Nat) (outgoing : Bool) (z : T) : m T := do
  let P := n * n
  let zn ← evoLn w s!"{nm}.layer_norm_in" P C z
  let gp (g p : String) : m T := do
    DeltaOps.sigmoidMul (← evoLin w s!"{nm}.{p}" P C C zn) (← evoLin w s!"{nm}.{g}" P C C zn)
  let x ← EvoOps.triProduct n C outgoing (← gp "linear_a_g" "linear_a_p") (← gp "linear_b_g" "linear_b_p")
  let y ← evoLin w s!"{nm}.linear_z" P C C (← evoLn w s!"{nm}.layer_norm_out" P C x)
  DeltaOps.sigmoidMul y (← evoLin w s!"{nm}.linear_g" P C C zn)

def evoTriAtt (w : String → T) (nm : String) (c : Evoformer.Config) (n : Nat) (starting : Bool) (z : T) : m T := do
  let C := c.pairDim
  let H := C / c.pairHead
  let D := c.pairHead
  let P := n * n
  let z ← if starting then pure z else Ops.embed C (pairT n) z
  let x ← evoLn w s!"{nm}.layer_norm" P C z
  let tb ← Ops.linear P H C (w s!"{nm}.linear.weight") x
  let q ← Ops.linear P (H * D) C (w s!"{nm}.mha.linear_q.weight") x
  let k ← Ops.linear P (H * D) C (w s!"{nm}.mha.linear_k.weight") x
  let v ← Ops.linear P (H * D) C (w s!"{nm}.mha.linear_v.weight") x
  let o ← EvoOps.attendBias n n H D (1 / Float.sqrt D.toFloat) q k v tb
  let y ← evoLin w s!"{nm}.mha.linear_o" P C (H * D) (← DeltaOps.sigmoidMul o (← evoLin w s!"{nm}.mha.linear_g" P (H * D) C x))
  if starting then pure y else Ops.embed C (pairT n) y

/-- `Evoformer.block`: the residue state `n × seqDim`, the pair state `(n·n) × pairDim`. -/
def blockEvo (c : Evoformer.Config) (w : String → T) (n : Nat) (s z : T) : m (T × T) := do
  let S := c.seqDim
  let C := c.pairDim
  let P := n * n
  let H := S / c.seqHead
  let D := c.seqHead
  let bias ← Ops.linear P H C (w "pair_to_sequence.linear.weight") (← evoLn w "pair_to_sequence.layernorm" P C z)
  let y ← evoLn w "layernorm_1" n S s
  let q ← Ops.linear n S S (w "seq_attention.q.weight") y
  let k ← Ops.linear n S S (w "seq_attention.k.weight") y
  let v ← Ops.linear n S S (w "seq_attention.v.weight") y
  let att ← EvoOps.attendBias 1 n H D (Float.pow D.toFloat (-0.5)) q k v bias
  let gated ← DeltaOps.sigmoidMul att (← evoLin w "seq_attention.g_proj" n S S y)
  let s ← Ops.add s (← evoLin w "seq_attention.o_proj" n S S gated)
  let s ← evoMlp w "mlp_seq" n S s
  let p ← evoLin w "sequence_to_pair.proj" n C S (← evoLn w "sequence_to_pair.layernorm" n S s)
  let half := C / 2
  let qj ← Ops.embed half ((Array.range P).map (· % n)) (← MlaOps.narrow n C 0 half p)
  let ki ← Ops.embed half ((Array.range P).map (· / n)) (← MlaOps.narrow n C half half p)
  let pq ← MlaOps.concat P half half (← EvoOps.mul qj ki) (← Ops.add qj (← Ops.scale (-1) ki))
  let mut z ← Ops.add z (← evoLin w "sequence_to_pair.o_proj" P C C pq)
  z ← Ops.add z (← evoTriMul w "tri_mul_out" n C true z)
  z ← Ops.add z (← evoTriMul w "tri_mul_in" n C false z)
  z ← Ops.add z (← evoTriAtt w "tri_att_start" c n true z)
  z ← Ops.add z (← evoTriAtt w "tri_att_end" c n false z)
  z ← evoMlp w "mlp_pair" P C z
  return (s, z)

instance referenceEvo : EvoOps Id FloatArray where
  mul := Evoformer.zipArr (· * ·)
  relu := Bert.mapArr (fun t => max t 0)
  attendBias G n H D scale q k v bias := Id.run do
    let W := H * D
    let mut out := FloatArray.emptyWithCapacity (G * n * W)
    for g in [0:G] do
      let rowOf (t : FloatArray) : FloatArray := ⟨t.data.extract (g * n * W) ((g + 1) * n * W)⟩
      let o := Evoformer.attend n H D (rowOf q) (rowOf k) (rowOf v) scale (fun h a b => bias[(a * n + b) * H + h]!)
      out := ⟨out.data ++ o.data⟩
    return out
  triProduct := Evoformer.triProduct

/-- `Evoformer.block` through the lowering on arrays (the reference instances). -/
def referenceEvoBlock (c : Evoformer.Config) (w : String → FloatArray) (n : Nat) (s z : FloatArray) :
    FloatArray × FloatArray :=
  let pw := evoWeights c w
  let get := fun nm => ((pw.find? (·.1 == nm)).map (·.2.2)).getD .empty
  blockEvo (m := Id) c get n s z

end LMProof.Lower
