import JaxProof.Grad
import JaxProof.Xla
import ProofFormer.Autodiff
import ProofFormer.TensorSuite

/-!
# Checking the gradient programs on XLA

* `gradCase`: one block at random widths. XLA runs the program `lossAndGrad`
  builds; ProofFormer's tape (`ProofFormer.AD.lossAndGrad`, on `Flat`) computes
  the same output, loss and gradients. Returns the largest relative difference.
* `trainTape`, `trainXla`: the student–teacher run of `proofformer-train`
  (16 sequences of 6 tokens, d = 4, k = 3, h = 8, AdamW, lr 0.01), once on the
  tape and once with every step a single XLA program (`Grad.adamStep`). The
  setup is copied from `ProofFormer.Train`, which can't be imported here (it
  defines `main`).

Core Lean only.
-/

namespace JaxProof.Check

open ProofFormer ProofFormer.Backend ProofFormer.TensorSuite JaxProof.Grad

/-- The largest entrywise difference, relative to the largest entry of `b`
(at least 1). -/
def relDiff (a b : FloatArray) : Float := Id.run do
  let mut d : Float := 0
  let mut m : Float := 1
  for i in [0:b.size] do
    d := max d (Float.abs (a[i]! - b[i]!))
    m := max m (Float.abs b[i]!)
  return if a.size == b.size then d / m else 1e300

/-- A literal program from row-major data. -/
def lit {s : List Nat} (x : FloatArray) : Hlo Float s := .lit (Dense.ofList 0 s x.toList)

def fields {d k h : Nat} {T : List Nat → Type} (b : BlockT T d k h)
    (f : {s : List Nat} → T s → α) : List α :=
  [f b.wq, f b.wk, f b.wv, f b.w₁, f b.b₁, f b.w₂, f b.b₂]

def hloFields {d k h : Nat} (b : BlockT (Hlo Float) d k h) : List AnyHlo :=
  [⟨_, b.wq⟩, ⟨_, b.wk⟩, ⟨_, b.wv⟩, ⟨_, b.w₁⟩, ⟨_, b.b₁⟩, ⟨_, b.w₂⟩, ⟨_, b.b₂⟩]

def flatBlock {d k h : Nat} (a : Array FloatArray) (i : Nat) : BlockT Flat d k h :=
  { wq := ⟨a[i]!⟩, wk := ⟨a[i+1]!⟩, wv := ⟨a[i+2]!⟩, w₁ := ⟨a[i+3]!⟩, b₁ := ⟨a[i+4]!⟩,
    w₂ := ⟨a[i+5]!⟩, b₂ := ⟨a[i+6]!⟩ }

def litBlock {d k h : Nat} (b : BlockT Flat d k h) : BlockT (Hlo Float) d k h :=
  { wq := lit b.wq.data, wk := lit b.wk.data, wv := lit b.wv.data, w₁ := lit b.w₁.data,
    b₁ := lit b.b₁.data, w₂ := lit b.w₂.data, b₂ := lit b.b₂.data }

/-! ## Gradients at random widths -/

/-- One block at widths from `seed`: XLA's output, loss and gradients against
the tape's; the largest relative difference and the widths. -/
def gradCase (seed : Nat) (mutant : Bool := false) : IO (Float × String) := do
  let g : Rng := ⟨seed.toUInt64 * 2862933555777941757 + 29⟩
  let (u, g) := g.floats 4
  let pick (x : Float) (hi : Nat) : Nat := 1 + ((x + 1) / 2 * hi.toFloat).floor.toUInt64.toNat % hi
  let d := pick u[0]! 24
  let k := pick u[1]! 24
  let h := pick u[2]! 32
  let n := pick u[3]! 32
  let (blk, g) := g.block d k h
  let (xs, g) := g.dense [n, d]
  let (tgt, _) := g.dense [n, d]
  let scale := Float.sqrt k.toFloat
  let bf : BlockT Flat d k h := BlockT.ofBlock blk
  let xf : Flat [n, d] := ofDense (T := Flat) xs
  let tf : FloatArray := (ofDense (T := Flat) (s := [n, d]) tgt).data
  let (yT, lT, gT) := ProofFormer.AD.lossAndGrad bf scale xf tf
  let o : Out Float d k h n := lossAndGrad (litBlock bf) scale (lit xf.data) (lit tf)
  let outs ← runPrintedMany (printMany ([⟨_, o.y⟩, ⟨_, o.loss⟩] ++ hloFields o.grads) mutant)
  let want : List FloatArray := [yT.data, ⟨#[lT]⟩] ++ fields gT (·.data)
  let worst := (outs.toList.zip want).foldl (fun m (a, b) => max m (relDiff a b)) 0
  return (if outs.size == want.length then worst else 1e300, s!"d={d} k={k} h={h} n={n}")

/-! ## Training, as in `ProofFormer.Train` -/

abbrev D := 4
abbrev K := 3
abbrev H := 8
abbrev N := 6

def trainScale : Float := Float.sqrt K.toFloat

def mapFlat {d k h : Nat} (f : FloatArray → FloatArray → FloatArray) (a b : BlockT Flat d k h) :
    BlockT Flat d k h :=
  { wq := ⟨f a.wq.data b.wq.data⟩, wk := ⟨f a.wk.data b.wk.data⟩, wv := ⟨f a.wv.data b.wv.data⟩,
    w₁ := ⟨f a.w₁.data b.w₁.data⟩, b₁ := ⟨f a.b₁.data b.b₁.data⟩, w₂ := ⟨f a.w₂.data b.w₂.data⟩,
    b₂ := ⟨f a.b₂.data b.b₂.data⟩ }

/-- `ProofFormer.Train.randBlock`. -/
def randBlock (seed : Nat) (amp : Float) : BlockT Flat D K H :=
  let (blk, _) := (Rng.mk (seed.toUInt64 * 7919 + 3)).block D K H
  let blk : BlockT Flat D K H := BlockT.ofBlock blk
  mapFlat (fun a _ => Flat.map (· * (2 * amp)) a) blk blk

/-- `ProofFormer.Train.batch`. -/
def batch (seed count : Nat) : List (Flat [N, D]) := Id.run do
  let mut g : Rng := ⟨seed.toUInt64 + 11⟩
  let mut out := #[]
  for _ in [0:count] do
    let (x, g') := g.dense [N, D]
    out := out.push (ofDense (T := Flat) x)
    g := g'
  return out.toList

def zeros : BlockT Flat D K H := mapFlat (fun a _ => Flat.map (fun _ => 0) a) (randBlock 0 1) (randBlock 0 1)

/-- The teacher's data: 16 sequences and the teacher's outputs on them. -/
def data : List (Flat [N, D] × FloatArray) :=
  let teacher := randBlock 1 1.0
  (batch 5 16).map fun x => (x, (teacher.run trainScale x).data)

/-- `ProofFormer.Train.Adam.step`, on the flat backend. -/
def adamFlat (m v w g : BlockT Flat D K H) (t : Nat) (lr : Float)
    (β₁ : Float := 0.9) (β₂ : Float := 0.999) (ε : Float := 1e-8) (wd : Float := 0) :
    BlockT Flat D K H × BlockT Flat D K H × BlockT Flat D K H :=
  let m := mapFlat (Flat.zipWith fun m g => β₁ * m + (1 - β₁) * g) m g
  let v := mapFlat (Flat.zipWith fun v g => β₂ * v + (1 - β₂) * g * g) v g
  let c₁ := 1 - Float.pow β₁ t.toFloat
  let c₂ := 1 - Float.pow β₂ t.toFloat
  let upd := mapFlat (Flat.zipWith fun m v => (m / c₁) / (Float.sqrt (v / c₂) + ε)) m v
  let w := mapFlat (Flat.zipWith fun w u => w - lr * (u + wd * w)) w upd
  (m, v, w)

/-- The tape's run: the mean loss every `every` steps, and the final weights. -/
def trainTape (steps every : Nat) (lr : Float) : List (Nat × Float) × BlockT Flat D K H := Id.run do
  let k := data.length.toFloat
  let mut w := randBlock 2 0.5
  let mut m := zeros
  let mut v := zeros
  let mut log := #[]
  for s in [0:steps + 1] do
    let mut l : Float := 0
    let mut g := zeros
    for (x, t) in data do
      let (_, li, gi) := ProofFormer.AD.lossAndGrad w trainScale x t
      l := l + li
      g := mapFlat ProofFormer.AD.addArr g gi
    let gm := mapFlat (fun a _ => Flat.map (· / k) a) g g
    if s % every == 0 then log := log.push (s, l / k)
    if s < steps then
      let (m', v', w') := adamFlat m v w gm (s + 1) lr
      m := m'; v := v'; w := w'
  return (log.toList, w)

/-- The same run with every step one XLA program: the weights and moments go
round through XLA, and nothing is computed in Lean but the step's two bias
corrections. -/
def trainXla (steps every : Nat) (lr : Float) : IO (List (Nat × Float) × BlockT Flat D K H) := do
  let β₁ : Float := 0.9
  let β₂ : Float := 0.999
  let dataH := data.map fun (x, t) => (lit (s := [N, D]) x.data, lit (s := [N, D]) t)
  let mut w := randBlock 2 0.5
  let mut m := zeros
  let mut v := zeros
  let mut log := #[]
  for s in [0:steps + 1] do
    let t := s + 1
    let args : AdamArgs Float :=
      { lr, β₁, β₂, ε := 1e-8, wd := 0,
        c₁ := 1 - Float.pow β₁ t.toFloat, c₂ := 1 - Float.pow β₂ t.toFloat }
    let (l, w', m', v') := adamStep (litBlock w) (litBlock m) (litBlock v) trainScale dataH args
    let outs ← runPrintedMany (printMany ([⟨_, l⟩] ++ hloFields w' ++ hloFields m' ++ hloFields v'))
    if s % every == 0 then log := log.push (s, outs[0]![0]!)
    if s < steps then
      w := flatBlock outs 1
      m := flatBlock outs 8
      v := flatBlock outs 15
  return (log.toList, w)

end JaxProof.Check
