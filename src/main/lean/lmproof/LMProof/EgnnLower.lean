import LMProof.MambaLower
import LMProof.Egnn

/-!
# The VN-EGNN over any tensor backend (A12)

`forwardEgnn` is `Egnn.forward` written once against `Ops` (`embed` gathers
the rows of each end of the edges, `linear`, `add`, `scale`), `EncOps.bias`,
`MlaOps.concat`, `MambaOps.silu`, and four more operations, `EgnnOps`: the
graph-wide LayerNorm, row lengths, `CoorsNorm` times the position weight,
and the mean over each destination's incoming edges.

A backend does the scatter as it likes: libtorch with `index_add`, XLA and
tileproof as a product with an `Nd × E` matrix of `1/deg` made on the host
(`meanMatrix`). The reference instance is `Egnn.forward` bit for bit
(`lmproof-egnn`).
-/

namespace LMProof.Lower

open LMProof.Model LMProof.Egnn

class EgnnOps (m : Type → Type) (T : Type) where
  /-- `torch_geometric`'s graph-mode `LayerNorm` of a `· × F` array (the
  mean and biased deviation of all of it, `ε = 10⁻⁵`), weight and bias `F`. -/
  graphNorm (F : Nat) (x w b : T) : m T
  /-- The length of each row of `rows × d`: `rows × 1`. -/
  rowNorm (rows d : Nat) (x : T) : m T
  /-- `dir / max(dist, 10⁻⁸) · scale · w` on `rows × 3` (`dist`, `w`: `rows × 1`;
  `scale` one entry). -/
  coors (rows : Nat) (dir dist w scale : T) : m T
  /-- The mean of the rows of `x` (`E × F`) going to each of `Nd` destinations
  (`dst`, one per row), zero for none: `Nd × F`. -/
  scatterMean (Nd F : Nat) (dst : Array Nat) (x : T) : m T

variable [Monad m] [Ops m T] [EncOps m T] [MlaOps m T] [MambaOps m T] [EgnnOps m T]

/-- `Linear, SiLU, Linear` (`nm.0`, `nm.3`). -/
def egnnMlp (w : String → T) (nm : String) (rows i h o : Nat) (x : T) : m T := do
  let lin (k : String) (o i : Nat) (x : T) : m T := do
    EncOps.bias rows o (← Ops.linear rows o i (w s!"{nm}.{k}.weight") x) (w s!"{nm}.{k}.bias")
  lin "3" o h (← MambaOps.silu (← lin "0" h i x))

/-- One `EGNNLayer`: `Egnn.egnnLayer`. -/
def egnnConv (w : String → T) (p : String) (F Nd : Nat) (edges : Edges) (xs ps xd pd : T) : m (T × T) := do
  let E := edges.size
  let src := edges.map (·.1)
  let dst := edges.map (·.2)
  let nw := w s!"{p}.node_norm.weight"
  let nb := w s!"{p}.node_norm.bias"
  let xi ← EgnnOps.graphNorm F (← Ops.embed F dst xd) nw nb
  let xj ← EgnnOps.graphNorm F (← Ops.embed F src xs) nw nb
  let dir ← Ops.add (← Ops.embed 3 dst pd) (← Ops.scale (-1) (← Ops.embed 3 src ps))
  let dist ← EgnnOps.rowNorm E 3 dir
  let msg ← egnnMlp w s!"{p}.message_net" E (2 * F + 1) F F
    (← MlaOps.concat E (2 * F) 1 (← MlaOps.concat E F F xi xj) dist)
  let pm ← EgnnOps.coors E dir dist (← egnnMlp w s!"{p}.pos_net" E F F 1 msg) (w s!"{p}.coors_norm.scale")
  let upd ← egnnMlp w s!"{p}.update_net" Nd (2 * F) F F
    (← MlaOps.concat Nd F F xd (← EgnnOps.scatterMean Nd F dst msg))
  return (← Ops.add upd xd, ← Ops.add pd (← EgnnOps.scatterMean Nd 3 dst pm))

/-- What `forwardEgnn` returns: `Egnn.Out` on a backend. -/
structure EgnnOut (T : Type) where
  segmentation : T
  posV : T
  xV : T
  confidence : T

/-- The VN-EGNN on `na` atoms and `nv` virtual nodes: `Egnn.forward`. -/
def forwardEgnn (c : Egnn.Config) (w : String → T) (na nv : Nat) (xa pa xv pv : T) (aa : Edges) :
    m (EgnnOut T) := do
  let F := c.width
  let av : Edges := (Array.range (nv * na)).map fun k => (k % na, k / na)
  let va : Edges := (Array.range (nv * na)).map fun k => (k / na, k % na)
  let inp (rows : Nat) (x : T) : m T := do
    EncOps.bias rows F (← Ops.linear rows F c.inputC (w "input_mapping.weight") x) (w "input_mapping.bias")
  let mut xa ← inp na xa
  let mut xv ← inp nv xv
  let mut pa := pa
  let mut pv := pv
  for l in [0:c.layers] do
    let (x1, p1) ← egnnConv w s!"layers.{l}.atom_to_atom" F na aa xa pa xa pa
    let (x2, p2) ← egnnConv w s!"layers.{l}.atom_to_global_node" F nv av x1 p1 xv pv
    let (x3, p3) ← egnnConv w s!"layers.{l}.global_node_to_atom" F na va x2 p2 x1 p1
    xa := x3; pa := p3; xv := x2; pv := p2
  return { segmentation := ← egnnMlp w "head" na F F 1 xa, posV := pv, xV := xv,
           confidence := ← egnnMlp w "confidence_mlp" nv F F 1 xv }

/-- The `Nd × E` matrix whose row `i` has `1/deg(i)` at each edge into `i`:
`scatterMean` as a product, for a backend without a scatter. -/
def meanMatrix (Nd : Nat) (dst : Array Nat) : FloatArray := Id.run do
  let E := dst.size
  let mut deg := Array.replicate Nd 0.0
  for i in dst do deg := deg.modify i (· + 1)
  return ⟨(Array.range (Nd * E)).map fun k =>
    let i := k / E
    if dst[k % E]! == i then 1 / deg[i]! else 0⟩

instance referenceEgnn : EgnnOps Id FloatArray where
  graphNorm F x w b := Egnn.graphNorm F w b x
  rowNorm := Egnn.rowNorm
  coors := Egnn.coors
  scatterMean := Egnn.scatterMean

/-- `Egnn.forward` through the lowering on arrays (the reference instances). -/
def referenceEgnnForward (c : Egnn.Config) (w : String → FloatArray) (na nv : Nat)
    (xa pa xv pv : FloatArray) (aa : Edges) : Egnn.Out :=
  let o := forwardEgnn (m := Id) c w na nv xa pa xv pv aa
  { segmentation := o.segmentation, posV := o.posV, xV := o.xV, confidence := o.confidence }

end LMProof.Lower
