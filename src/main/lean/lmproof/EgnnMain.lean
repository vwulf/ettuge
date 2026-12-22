import LMProof.EgnnLower
import LMProof.Check
import LMProof.Safetensors
import LMProof.BackendCheck

/-!
`lmproof-egnn`: owkin's VN-EGNN (A12, `owkin/apholo8-egnn` in `.lake/egnn`,
from `scripts/fetch-egnn.sh`). Exits non-zero on a failure; skips when the
checkpoint is missing.

1. **Against owkin's code** in float64 (`scripts/make-egnn-fixtures.py`,
   `test/egnn.safetensors`): a made-up protein of 32 residues with 8 virtual
   nodes; the per-residue binding-site logits, the virtual nodes' positions
   and features, and their confidence logits.
2. **E(3) equivariance in Float**: the same protein rotated (and reflected)
   by an orthogonal matrix and shifted; the logits and features stay, the
   virtual nodes move with it (to rounding: the proof is over a field).
3. **The lowering**: `Lower.forwardEgnn` on the reference instances is
   `Egnn.forward`, bit for bit.
-/

open LMProof LMProof.Check LMProof.Egnn
open LMProof.BackendCheck (relDiff)
open LMProof.Model (sci)

/-- An orthogonal 3 × 3 matrix with determinant −1 (a rotation by Euler
angles, then a reflection), row-major. -/
def orth : Array Float := Id.run do
  let (a, b, c) := (0.7, -1.3, 2.1)
  let rz := #[Float.cos a, -Float.sin a, 0, Float.sin a, Float.cos a, 0, 0, 0, 1]
  let ry := #[Float.cos b, 0, Float.sin b, 0, 1, 0, -Float.sin b, 0, Float.cos b]
  let rx := #[1, 0, 0, 0, Float.cos c, -Float.sin c, 0, Float.sin c, Float.cos c]
  let mul := fun (p q : Array Float) => (Array.range 9).map fun k =>
    (List.range 3).foldl (fun s m => s + p[(k / 3) * 3 + m]! * q[m * 3 + k % 3]!) 0
  let r := mul rz (mul ry rx)
  return r.mapIdx fun k v => if k % 3 == 0 then -v else v

/-- `x ↦ Q x + t` on each row of a `· × 3` array. -/
def moveRows (Q : Array Float) (t : Array Float) (x : FloatArray) : FloatArray :=
  ⟨(Array.range x.size).map fun k =>
    let r := k / 3
    let a := k % 3
    Q[a * 3]! * x[r * 3]! + Q[a * 3 + 1]! * x[r * 3 + 1]! + Q[a * 3 + 2]! * x[r * 3 + 2]! + t[a]!⟩

def main : IO UInt32 := do
  let dir := ".lake/egnn"
  unless ← System.FilePath.pathExists s!"{dir}/model.safetensors" do
    IO.println "owkin/apholo8-egnn: skipped (run scripts/fetch-egnn.sh to fetch it)"
    return 0
  let c := apholo
  let file ← Safetensors.load s!"{dir}/model.safetensors"
  for (nm, shape) in c.specs do
    match file.get? nm with
    | some t => if t.shape != shape then throw (IO.userError s!"{nm}: shape {t.shape}, expected {shape}")
    | none => throw (IO.userError s!"missing {nm}")
  let w := fun nm => ((file.get? nm).map (·.data)).getD .empty
  let mut failures := 0
  let (na, nv) := (32, 8)
  let fx ← Safetensors.load "test/egnn.safetensors"
  let get := fun k => ((fx.get? k).map (·.data)).getD .empty
  let e2 := get "edge_aa"
  let E := e2.size / 2
  let aa : Edges := (Array.range E).map fun k => (e2[k]!.toUInt64.toNat, e2[E + k]!.toUInt64.toNat)
  let (xa, pa, xv, pv) := (get "x_atom", get "pos_atom", get "x_gn", get "pos_gn")
  -- 1: against owkin's code.
  let t0 ← IO.monoMsNow
  let o := forward c w na nv xa pa xv pv aa
  let ms := (← IO.monoMsNow) - t0
  let checks := #[("segmentation logits", o.segmentation, get "segmentation"),
    ("virtual-node positions", o.posV, get "pos_gn_out"), ("virtual-node features", o.xV, get "x_gn_out"),
    ("confidence logits", o.confidence, get "confidence")]
  for (nm, a, b) in checks do
    let e := relDiff a b
    IO.println s!"owkin/apholo8-egnn (5 layers, 100 wide, 8 virtual nodes), 32 residues, {aa.size} edges, {nm} vs owkin's code float64: {sci e} (relative)"
    if !(e < 1e-12) then IO.println s!"FAIL: {nm}"; failures := failures + 1
  IO.println s!"  forward: {ms} ms"
  -- 2: E(3) equivariance in Float.
  let Q := orth
  let t := #[1.5, -0.7, 2.25]
  let o2 := forward c w na nv xa (moveRows Q t pa) xv (moveRows Q t pv) aa
  let eqs := #[("segmentation logits", o2.segmentation, o.segmentation), ("virtual-node features", o2.xV, o.xV),
    ("confidence logits", o2.confidence, o.confidence), ("virtual-node positions", o2.posV, moveRows Q t o.posV)]
  for (nm, a, b) in eqs do
    let e := relDiff a b
    IO.println s!"E(3) equivariance (a reflection and rotation, then a shift): {nm}, moved input vs moved output: {sci e} (relative)"
    if !(e < 1e-12) then IO.println s!"FAIL: equivariance of {nm}"; failures := failures + 1
  -- 3: the lowering on the reference instances.
  let r := Lower.referenceEgnnForward c w na nv xa pa xv pv aa
  let same := fun (a b : FloatArray) => a.size == b.size && (Array.range a.size).all fun i => a[i]!.toBits == b[i]!.toBits
  let exact := same r.segmentation o.segmentation && same r.posV o.posV && same r.xV o.xV && same r.confidence o.confidence
  IO.println s!"the lowering (Lower.forwardEgnn) on the reference instances vs Egnn.forward, bit for bit: {exact}"
  if !exact then IO.println "FAIL: the lowering"; failures := failures + 1
  if failures == 0 then IO.println "all EGNN checks pass" else IO.println s!"{failures} failures"
  return if failures == 0 then 0 else 1
