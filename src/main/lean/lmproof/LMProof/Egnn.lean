import LMProof.Fno
import LMProof.Compose
import LMProof.Dit

/-!
# E(n)-equivariant graph networks (A12)

An EGNN (Satorras et al., 2021) passes messages over a graph of points with
features `hᵢ` and positions `xᵢ ∈ ℝⁿ`. Each message is a function of the two
features and the squared distance, `mᵢⱼ = φₑ(hᵢ, hⱼ, ‖xᵢ − yⱼ‖²)`; each point
moves along the differences, `xᵢ' = xᵢ + Σⱼ (xᵢ − yⱼ) φₓ(mᵢⱼ)`; the features
update from the messages, `hᵢ' = φₕ(hᵢ, mᵢ)`. A VN-EGNN (Sestak et al., 2024)
adds a few **virtual nodes** with their own positions: each layer passes
atoms → atoms, atoms → virtual nodes, virtual nodes → atoms. `forward` is
owkin's VN-EGNN (`owkin/apholo8-egnn`, trained to find protein binding
sites, the virtual nodes ending on the pockets), as `torch_geometric` runs
it: graph-wide LayerNorm of the features of each end of the edges, distance
(not squared) into the message MLP, `CoorsNorm` (the direction, unit length,
times a learnt scale), mean aggregation, a residual.

**E(n) equivariance, proved.** Over any field, for any orthogonal `Q`
(`QᵀQ = 1`) and translation `t`: moving every input point by
`x ↦ Q x + t` leaves every message unchanged and moves every output point
the same way (`conv_equivariant`), whatever the message, weight and update
functions are, as long as they see positions only through the squared
distances. So a whole VN-EGNN of any depth is equivariant
(`run_equivariant`): rotate, reflect or shift a protein and the features
stay, the virtual nodes rotate, reflect or shift with it. Core Lean (`grind`
over `Lean.Grind.Field`); the axioms are `propext`, `Classical.choice` and
`Quot.sound`. In Float, `lmproof-egnn` checks the same for a rotation.
-/

namespace LMProof.Egnn

open LMProof.Fno (sumR sumR_congr sumR_add sumR_mul sumR_comm sumR_single)

/-! ## E(n) equivariance, proved -/

section Proved

variable {R : Type} [Lean.Grind.Field R]

theorem sumR_sub (n : Nat) (f g : Nat → R) : sumR n (fun i => f i - g i) = sumR n f - sumR n g := by
  induction n with
  | zero => simp only [sumR]; grind
  | succ n ih => simp only [sumR]; rw [ih]; grind

theorem sumR_mul_right (n : Nat) (a : R) (f : Nat → R) : sumR n (fun i => f i * a) = sumR n f * a := by
  rw [show (fun i => f i * a) = (fun i => a * f i) from funext fun i => Lean.Grind.CommSemiring.mul_comm _ _,
    sumR_mul, Lean.Grind.CommSemiring.mul_comm]

/-- `Q v` for an `n × n` matrix `Q`. -/
def act (n : Nat) (Q : Nat → Nat → R) (v : Nat → R) : Nat → R := fun a => sumR n (fun b => Q a b * v b)

/-- `QᵀQ = 1`: rotations and reflections. -/
def Orthogonal (n : Nat) (Q : Nat → Nat → R) : Prop :=
  ∀ b c, b < n → c < n → sumR n (fun a => Q a b * Q a c) = if b = c then 1 else 0

/-- `v ↦ Q v + t`. -/
def move (n : Nat) (Q : Nat → Nat → R) (t v : Nat → R) : Nat → R := fun a => act n Q v a + t a

/-- `‖u − v‖²` in the first `n` coordinates. -/
def sqDist (n : Nat) (u v : Nat → R) : R := sumR n (fun a => (u a - v a) * (u a - v a))

theorem act_sub (n : Nat) (Q : Nat → Nat → R) (u v : Nat → R) (a : Nat) :
    act n Q u a - act n Q v a = act n Q (fun b => u b - v b) a := by
  unfold act
  rw [← sumR_sub]
  exact sumR_congr _ _ _ (fun b _ => by grind)

theorem act_add (n : Nat) (Q : Nat → Nat → R) (u v : Nat → R) (a : Nat) :
    act n Q u a + act n Q v a = act n Q (fun b => u b + v b) a := by
  unfold act
  rw [← sumR_add]
  exact sumR_congr _ _ _ (fun b _ => by grind)

/-- `Σⱼ (Q vⱼ) sⱼ = Q (Σⱼ vⱼ sⱼ)`. -/
theorem act_sum (n N : Nat) (Q : Nat → Nat → R) (v : Nat → Nat → R) (s : Nat → R) (a : Nat) :
    sumR N (fun j => act n Q (v j) a * s j) = act n Q (fun b => sumR N (fun j => v j b * s j)) a := by
  unfold act
  have h1 : (fun j => sumR n (fun b => Q a b * v j b) * s j) = fun j => sumR n (fun b => Q a b * (v j b * s j)) :=
    funext fun j => by rw [← sumR_mul_right]; exact sumR_congr _ _ _ (fun b _ => by grind)
  rw [h1, sumR_comm]
  exact sumR_congr _ _ _ (fun b _ => by rw [sumR_mul])

/-- An orthogonal map keeps lengths: `‖Q d‖² = ‖d‖²`. -/
theorem sqNorm_act (n : Nat) (Q : Nat → Nat → R) (hQ : Orthogonal n Q) (d : Nat → R) :
    sumR n (fun a => act n Q d a * act n Q d a) = sumR n (fun b => d b * d b) := by
  have h1 : (fun a => act n Q d a * act n Q d a) =
      fun a => sumR n (fun b => sumR n (fun c => Q a b * Q a c * (d b * d c))) := by
    funext a
    unfold act
    rw [← sumR_mul_right]
    exact sumR_congr _ _ _ (fun b _ => by rw [← sumR_mul]; exact sumR_congr _ _ _ (fun c _ => by grind))
  rw [h1, sumR_comm]
  apply sumR_congr
  intro b hb
  rw [sumR_comm]
  have h2 : ∀ c, c < n → sumR n (fun a => Q a b * Q a c * (d b * d c)) = (if b = c then 1 else 0) * (d b * d c) := by
    intro c hc
    rw [sumR_mul_right, hQ b c hb hc]
  rw [sumR_congr _ _ _ h2, sumR_single n b _ hb (fun c _ hcb => by
    have : ¬ b = c := fun e => hcb e.symm
    simp only [this, ite_false]; grind)]
  simp only [ite_true]; grind

/-- Moved points are as far apart as before. -/
theorem sqDist_move (n : Nat) (Q : Nat → Nat → R) (hQ : Orthogonal n Q) (t u v : Nat → R) :
    sqDist n (move n Q t u) (move n Q t v) = sqDist n u v := by
  unfold sqDist
  have h : ∀ a, move n Q t u a - move n Q t v a = act n Q (fun b => u b - v b) a := fun a => by
    unfold move; rw [← act_sub]; grind
  simp only [h]
  exact sqNorm_act n Q hQ _

/-- One round of messages from `Ns` source points `y` to destination points
`x`: the message `edge i j d²` and the weight `weight i j d² m` of `xᵢ − yⱼ`
see the positions only through `d² = ‖xᵢ − yⱼ‖²`; anything else (features,
the graph, the aggregation, a learnt scale) is in the functions. -/
structure Conv (R M : Type) where
  edge : Nat → Nat → R → M
  weight : Nat → Nat → R → M → R

/-- The messages `mᵢⱼ` and the moved points `xᵢ + Σⱼ (xᵢ − yⱼ) wᵢⱼ`. -/
def conv {M : Type} (n Ns : Nat) (c : Conv R M) (x y : Nat → Nat → R) : (Nat → Nat → M) × (Nat → Nat → R) :=
  (fun i j => c.edge i j (sqDist n (x i) (y j)),
   fun i a => x i a + sumR Ns (fun j => (x i a - y j a) *
     c.weight i j (sqDist n (x i) (y j)) (c.edge i j (sqDist n (x i) (y j)))))

/-- **Equivariance of one round**: moving all points by `Q · + t` keeps the
messages and moves the outputs by `Q · + t`. -/
theorem conv_equivariant {M : Type} (n Ns : Nat) (c : Conv R M) (Q : Nat → Nat → R) (hQ : Orthogonal n Q)
    (t : Nat → R) (x y : Nat → Nat → R) :
    conv n Ns c (fun i => move n Q t (x i)) (fun j => move n Q t (y j)) =
      ((conv n Ns c x y).1, fun i => move n Q t ((conv n Ns c x y).2 i)) := by
  unfold conv
  simp only [sqDist_move n Q hQ]
  congr 1
  funext i a
  have h : ∀ j, move n Q t (x i) a - move n Q t (y j) a = act n Q (fun b => x i b - y j b) a := fun j => by
    unfold move; rw [← act_sub]; grind
  simp only [h]
  rw [act_sum n Ns Q (fun j b => x i b - y j b)]
  unfold move
  rw [← act_add]
  grind

/-- A VN-EGNN's state: atom features and positions, virtual-node features and positions. -/
structure State (R H : Type) where
  ha : Nat → H
  pa : Nat → Nat → R
  hv : Nat → H
  pv : Nat → Nat → R

/-- One VN-EGNN layer: atoms → atoms, atoms → virtual nodes, virtual nodes →
atoms. Each round's `Conv` and feature update are built from the current
features (of the sources, then of the destinations). -/
structure Layer (R H M : Type) where
  aa : (Nat → H) → Conv R M
  aaNode : (Nat → H) → Nat → (Nat → M) → H
  av : (Nat → H) → (Nat → H) → Conv R M
  avNode : (Nat → H) → (Nat → H) → Nat → (Nat → M) → H
  va : (Nat → H) → (Nat → H) → Conv R M
  vaNode : (Nat → H) → (Nat → H) → Nat → (Nat → M) → H

/-- A layer on `na` atoms and `nv` virtual nodes in `n` dimensions. -/
def Layer.run {H M : Type} (n na nv : Nat) (L : Layer R H M) (s : State R H) : State R H :=
  let r1 := conv n na (L.aa s.ha) s.pa s.pa
  let ha1 := fun i => L.aaNode s.ha i (r1.1 i)
  let r2 := conv n na (L.av ha1 s.hv) s.pv r1.2
  let hv := fun i => L.avNode ha1 s.hv i (r2.1 i)
  let r3 := conv n nv (L.va hv ha1) r1.2 r2.2
  { ha := fun i => L.vaNode hv ha1 i (r3.1 i), pa := r3.2, hv := hv, pv := r2.2 }

/-- Move every position. -/
def State.move {H : Type} (n : Nat) (Q : Nat → Nat → R) (t : Nat → R) (s : State R H) : State R H :=
  { s with pa := fun i => LMProof.Egnn.move n Q t (s.pa i), pv := fun i => LMProof.Egnn.move n Q t (s.pv i) }

theorem Layer.run_equivariant {H M : Type} (n na nv : Nat) (L : Layer R H M) (Q : Nat → Nat → R)
    (hQ : Orthogonal n Q) (t : Nat → R) (s : State R H) :
    L.run n na nv (s.move n Q t) = (L.run n na nv s).move n Q t := by
  simp only [Layer.run, State.move]
  rw [conv_equivariant n na _ Q hQ t s.pa s.pa]
  simp only []
  rw [conv_equivariant n na _ Q hQ t s.pv _]
  simp only []
  rw [conv_equivariant n nv _ Q hQ t _ _]

/-- A VN-EGNN: the layers in order. -/
def run {H M : Type} (n na nv : Nat) (layers : List (Layer R H M)) (s : State R H) : State R H :=
  Compose.stack (Layer.run n na nv) layers s

/-- **E(n) equivariance of a VN-EGNN of any depth**: rotate, reflect or
shift the input and the features are the same, the positions move with it. -/
theorem run_equivariant {H M : Type} (n na nv : Nat) (layers : List (Layer R H M)) (Q : Nat → Nat → R)
    (hQ : Orthogonal n Q) (t : Nat → R) (s : State R H) :
    run n na nv layers (s.move n Q t) = (run n na nv layers s).move n Q t :=
  (Compose.stack_commutes (State.move n Q t) (fun _ => True) _ layers
    (fun L _ s _ => ⟨Layer.run_equivariant n na nv L Q hQ t s, trivial⟩) s trivial).1

end Proved

/-- info: 'LMProof.Egnn.run_equivariant' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms run_equivariant

/-! ## On Float: owkin's VN-EGNN -/

structure Config where
  inputC : Nat
  width : Nat
  layers : Nat
  deriving Repr

/-- `owkin/apholo8-egnn`: 2560 ESM-2 3B features + 21 residue types, 100 wide, 5 layers. -/
def apholo : Config := { inputC := 2581, width := 100, layers := 5 }

/-- An edge list, source `j` → destination `i`. -/
abbrev Edges := Array (Nat × Nat)

/-- Rows `idx` of a `· × F` array. -/
def gather (F : Nat) (x : FloatArray) (idx : Array Nat) : FloatArray := Id.run do
  let mut out := FloatArray.emptyWithCapacity (idx.size * F)
  for r in idx do
    for c in [0:F] do out := out.push x[r * F + c]!
  return out

/-- `torch_geometric`'s `LayerNorm` in `"graph"` mode with no batch: the
mean and (biased) standard deviation of the whole array, `(x − μ)/(σ + ε)`,
then a weight and bias per feature; `ε = 10⁻⁵`. -/
def graphNorm (F : Nat) (w b x : FloatArray) : FloatArray := Id.run do
  let n := x.size.toFloat
  let mut s := 0.0
  for v in x do s := s + v
  let mu := s / n
  let mut q := 0.0
  for v in x do q := q + (v - mu) * (v - mu)
  let sd := Float.sqrt (q / n) + 1e-5
  let mut out := FloatArray.emptyWithCapacity x.size
  for i in [0:x.size] do out := out.push ((x[i]! - mu) / sd * w[i % F]! + b[i % F]!)
  return out

/-- Columns side by side: `[a | b]` of `rows × p` and `rows × q`. -/
def catCols (rows p q : Nat) (a b : FloatArray) : FloatArray := Id.run do
  let mut out := FloatArray.emptyWithCapacity (rows * (p + q))
  for r in [0:rows] do
    for c in [0:p] do out := out.push a[r * p + c]!
    for c in [0:q] do out := out.push b[r * q + c]!
  return out

/-- `Linear, SiLU, Linear` (`nm.0`, `nm.3`; the dropout between is off in eval). -/
def mlp (w : String → FloatArray) (nm : String) (rows i h o : Nat) (x : FloatArray) : FloatArray :=
  Dit.lin w s!"{nm}.3" rows o h (Model.mapArr Model.silu (Dit.lin w s!"{nm}.0" rows h i x))

/-- `‖row‖` of each row of a `rows × d` array: `rows × 1`. -/
def rowNorm (rows d : Nat) (x : FloatArray) : FloatArray := Id.run do
  let mut out := FloatArray.emptyWithCapacity rows
  for r in [0:rows] do
    let mut s := 0.0
    for a in [0:d] do s := s + x[r * d + a]! * x[r * d + a]!
    out := out.push (Float.sqrt s)
  return out

/-- `CoorsNorm(dir) · w` on `rows` rows of 3: `dir / max(‖dir‖, 10⁻⁸) · scale · w`,
with `dist` = `‖dir‖` (`rows × 1`), `w` `rows × 1`, `scale` one entry. -/
def coors (rows : Nat) (dir dist w scale : FloatArray) : FloatArray := Id.run do
  let mut out := FloatArray.emptyWithCapacity (rows * 3)
  for r in [0:rows] do
    let nrm := max dist[r]! 1e-8
    for a in [0:3] do out := out.push (dir[r * 3 + a]! / nrm * scale[0]! * w[r]!)
  return out

/-- Row `i` of the result is the mean of the rows `e` of `x` (`E × F`) with
`dst[e] = i`, or zero if there are none: `Nd × F`. -/
def scatterMean (Nd F : Nat) (dst : Array Nat) (x : FloatArray) : FloatArray := Id.run do
  let mut acc := Array.replicate (Nd * F) 0.0
  let mut deg := Array.replicate Nd 0.0
  for e in [0:dst.size] do
    let i := dst[e]!
    deg := deg.modify i (· + 1)
    for c in [0:F] do acc := acc.modify (i * F + c) (· + x[e * F + c]!)
  return ⟨(Array.range (Nd * F)).map fun k => if deg[k / F]! > 0 then acc[k]! / deg[k / F]! else 0⟩

/-- One `EGNNLayer` (`p` = its weight prefix) from sources (features `xs`,
positions `ps`) to `Nd` destinations (`xd`, `pd`) over `edges`: returns the
destinations' new features and positions. -/
def egnnLayer (w : String → FloatArray) (p : String) (F Nd : Nat) (edges : Edges)
    (xs ps xd pd : FloatArray) : FloatArray × FloatArray :=
  let E := edges.size
  let src := edges.map (·.1)
  let dst := edges.map (·.2)
  let nw := w s!"{p}.node_norm.weight"
  let nb := w s!"{p}.node_norm.bias"
  let xi := graphNorm F nw nb (gather F xd dst)
  let xj := graphNorm F nw nb (gather F xs src)
  let dir := ProofFormer.AD.addArr (gather 3 pd dst) ⟨(gather 3 ps src).data.map (-1 * ·)⟩
  let dist := rowNorm E 3 dir
  let m := mlp w s!"{p}.message_net" E (2 * F + 1) F F (catCols E (2 * F) 1 (catCols E F F xi xj) dist)
  let pm := coors E dir dist (mlp w s!"{p}.pos_net" E F F 1 m) (w s!"{p}.coors_norm.scale")
  let upd := mlp w s!"{p}.update_net" Nd (2 * F) F F (catCols Nd F F xd (scatterMean Nd F dst m))
  (ProofFormer.AD.addArr upd xd, ProofFormer.AD.addArr pd (scatterMean Nd 3 dst pm))

/-- What `VNEGNN.forward` returns. -/
structure Out where
  /-- Per atom, before the sigmoid: is it in a binding site. -/
  segmentation : FloatArray
  /-- The virtual nodes' positions: the predicted pockets. -/
  posV : FloatArray
  xV : FloatArray
  /-- Per virtual node, before the sigmoid. -/
  confidence : FloatArray

/-- The VN-EGNN on `na` atoms and `nv` virtual nodes: input features
(`na × inputC`, `nv × inputC`), positions (`· × 3`), the atom-atom edges; atoms
and virtual nodes are joined both ways. -/
def forward (c : Config) (w : String → FloatArray) (na nv : Nat) (xa pa xv pv : FloatArray)
    (aa : Edges) : Out := Id.run do
  let F := c.width
  let av : Edges := (Array.range (nv * na)).map fun k => (k % na, k / na)
  let va : Edges := (Array.range (nv * na)).map fun k => (k / na, k % na)
  let mut xa := Dit.lin w "input_mapping" na F c.inputC xa
  let mut xv := Dit.lin w "input_mapping" nv F c.inputC xv
  let mut pa := pa
  let mut pv := pv
  for l in [0:c.layers] do
    let (x1, p1) := egnnLayer w s!"layers.{l}.atom_to_atom" F na aa xa pa xa pa
    let (x2, p2) := egnnLayer w s!"layers.{l}.atom_to_global_node" F nv av x1 p1 xv pv
    let (x3, p3) := egnnLayer w s!"layers.{l}.global_node_to_atom" F na va x2 p2 x1 p1
    xa := x3; pa := p3; xv := x2; pv := p2
  return { segmentation := mlp w "head" na F F 1 xa, posV := pv, xV := xv,
           confidence := mlp w "confidence_mlp" nv F F 1 xv }

/-- Every weight the model reads, with its shape. -/
def Config.specs (c : Config) : Array (String × List Nat) := Id.run do
  let F := c.width
  let mut out := #[("input_mapping.weight", [F, c.inputC]), ("input_mapping.bias", [F])]
  for nm in ["head", "confidence_mlp"] do
    out := out ++ #[(s!"{nm}.0.weight", [F, F]), (s!"{nm}.0.bias", [F]), (s!"{nm}.3.weight", [1, F]), (s!"{nm}.3.bias", [1])]
  for l in [0:c.layers] do
    for k in ["atom_to_atom", "atom_to_global_node", "global_node_to_atom"] do
      let p := s!"layers.{l}.{k}"
      out := out ++ #[(s!"{p}.coors_norm.scale", [1]), (s!"{p}.node_norm.weight", [F]), (s!"{p}.node_norm.bias", [F]),
        (s!"{p}.message_net.0.weight", [F, 2 * F + 1]), (s!"{p}.message_net.0.bias", [F]),
        (s!"{p}.message_net.3.weight", [F, F]), (s!"{p}.message_net.3.bias", [F]),
        (s!"{p}.update_net.0.weight", [F, 2 * F]), (s!"{p}.update_net.0.bias", [F]),
        (s!"{p}.update_net.3.weight", [F, F]), (s!"{p}.update_net.3.bias", [F]),
        (s!"{p}.pos_net.0.weight", [F, F]), (s!"{p}.pos_net.0.bias", [F]),
        (s!"{p}.pos_net.3.weight", [1, F]), (s!"{p}.pos_net.3.bias", [1])]
  return out

end LMProof.Egnn
