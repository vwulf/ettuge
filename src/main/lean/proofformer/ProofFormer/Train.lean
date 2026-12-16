import ProofFormer.Autodiff
import ProofFormer.TensorSuite

/-!
# Checking the tape and training a block on CPU (roadmap phase T3)

`lake exe proofformer-train`:

1. **forward**: the tape's forward value equals `BlockT.run` on `Flat`, bit for bit;
2. **gradients**: every parameter's gradient matches central finite differences
   (step `1e-5`, Float64) at a spread of coordinates;
3. **training**: a student block learns to imitate a random teacher block on a
   fixed batch of sequences, with AdamW. Everything is seeded, so the loss curve
   is the same on every run; it is the curve the torch backend (phase T5) has to
   reproduce.

Core Lean only.
-/

namespace ProofFormer.Train

open ProofFormer ProofFormer.Backend ProofFormer.AD ProofFormer.TensorSuite

abbrev D := 4
abbrev K := 3
abbrev H := 8
abbrev N := 6

/-- Apply `f` to every parameter tensor of one or two blocks. -/
def BlockT.map₂ {d k h : Nat} (f : FloatArray → FloatArray → FloatArray)
    (a b : BlockT Flat d k h) : BlockT Flat d k h where
  wq := ⟨f a.wq.data b.wq.data⟩
  wk := ⟨f a.wk.data b.wk.data⟩
  wv := ⟨f a.wv.data b.wv.data⟩
  w₁ := ⟨f a.w₁.data b.w₁.data⟩
  b₁ := ⟨f a.b₁.data b.b₁.data⟩
  w₂ := ⟨f a.w₂.data b.w₂.data⟩
  b₂ := ⟨f a.b₂.data b.b₂.data⟩

def BlockT.fields {d k h : Nat} (a : BlockT Flat d k h) : List (String × FloatArray) :=
  [("wq", a.wq.data), ("wk", a.wk.data), ("wv", a.wv.data), ("w₁", a.w₁.data),
   ("b₁", a.b₁.data), ("w₂", a.w₂.data), ("b₂", a.b₂.data)]

/-- Replace field number `f` of a block by `x`. -/
def BlockT.setField {d k h : Nat} (a : BlockT Flat d k h) (f : Nat) (x : FloatArray) :
    BlockT Flat d k h :=
  match f with
  | 0 => { a with wq := ⟨x⟩ } | 1 => { a with wk := ⟨x⟩ } | 2 => { a with wv := ⟨x⟩ }
  | 3 => { a with w₁ := ⟨x⟩ } | 4 => { a with b₁ := ⟨x⟩ } | 5 => { a with w₂ := ⟨x⟩ }
  | _ => { a with b₂ := ⟨x⟩ }

def scale : Float := Float.sqrt K.toFloat

def flatOf {s : List Nat} (x : Dense Float s) : Flat s := ofDense (T := Flat) x

/-- A random block on the flat backend; `amp` scales the weights. -/
def randBlock (seed : Nat) (amp : Float) : BlockT Flat D K H :=
  let (blk, _) := (Rng.mk (seed.toUInt64 * 7919 + 3)).block D K H
  let blk : BlockT Flat D K H := BlockT.ofBlock blk
  BlockT.map₂ (fun a _ => Flat.map (· * (2 * amp)) a) blk blk

/-- A batch of input sequences. -/
def batch (seed count : Nat) : List (Flat [N, D]) := Id.run do
  let mut g : Rng := ⟨seed.toUInt64 + 11⟩
  let mut out := #[]
  for _ in [0:count] do
    let (x, g') := g.dense [N, D]
    out := out.push (flatOf x)
    g := g'
  return out.toList

/-! ## 1–2. Forward and gradient checks -/

def loss (blk : BlockT Flat D K H) (xs : Flat [N, D]) (t : FloatArray) : Float :=
  (lossAndGrad blk scale xs t).2.1

/-- Largest relative error between the tape's gradient and a central difference,
over every fourth coordinate of every parameter. -/
def gradCheck (blk : BlockT Flat D K H) (xs : Flat [N, D]) (t : FloatArray) : Float := Id.run do
  let (_, _, g) := lossAndGrad blk scale xs t
  let eps := 1e-5
  let mut worst : Float := 0
  let mut fi := 0
  for ((_, w), (_, gw)) in (BlockT.fields blk).zip (BlockT.fields g) do
    for j in [0:w.size:4] do
      let plus := BlockT.setField blk fi (w.set! j (w.get! j + eps))
      let minus := BlockT.setField blk fi (w.set! j (w.get! j - eps))
      let fd := (loss plus xs t - loss minus xs t) / (2 * eps)
      let an := gw.get! j
      let err := Float.abs (fd - an) / Max.max 1e-6 (Max.max (Float.abs fd) (Float.abs an))
      worst := Max.max worst err
    fi := fi + 1
  return worst

/-! ## 3. Training with AdamW -/

structure Adam where
  m : BlockT Flat D K H
  v : BlockT Flat D K H
  t : Nat := 0

def zeros : BlockT Flat D K H := BlockT.map₂ (fun a _ => Flat.map (fun _ => 0) a) (randBlock 0 1) (randBlock 0 1)

def Adam.step (o : Adam) (w g : BlockT Flat D K H) (lr : Float)
    (β₁ : Float := 0.9) (β₂ : Float := 0.999) (ε : Float := 1e-8) (wd : Float := 0) :
    Adam × BlockT Flat D K H :=
  let t := o.t + 1
  let m := BlockT.map₂ (Flat.zipWith fun m g => β₁ * m + (1 - β₁) * g) o.m g
  let v := BlockT.map₂ (Flat.zipWith fun v g => β₂ * v + (1 - β₂) * g * g) o.v g
  let c₁ := 1 - Float.pow β₁ t.toFloat
  let c₂ := 1 - Float.pow β₂ t.toFloat
  let upd := BlockT.map₂ (Flat.zipWith fun m v => (m / c₁) / (Float.sqrt (v / c₂) + ε)) m v
  let w := BlockT.map₂ (Flat.zipWith fun w u => w - lr * (u + wd * w)) w upd
  ({ m, v, t }, w)

/-- Mean loss and summed-then-averaged gradient over a batch. -/
def batchGrad (blk : BlockT Flat D K H) (data : List (Flat [N, D] × FloatArray)) :
    Float × BlockT Flat D K H := Id.run do
  let k := data.length.toFloat
  let mut l : Float := 0
  let mut g := zeros
  for (x, t) in data do
    let (_, li, gi) := lossAndGrad blk scale x t
    l := l + li
    g := BlockT.map₂ AD.addArr g gi
  return (l / k, BlockT.map₂ (fun a _ => Flat.map (· / k) a) g g)

/-- Train a student on a teacher's outputs; returns the loss every `every` steps. -/
def train (steps every : Nat) (lr : Float) : List (Nat × Float) := Id.run do
  let teacher := randBlock 1 1.0
  let data := (batch 5 16).map fun x => (x, (teacher.run scale x).data)
  let mut w := randBlock 2 0.5
  let mut opt : Adam := { m := zeros, v := zeros }
  let mut log := #[]
  for s in [0:steps + 1] do
    let (l, g) := batchGrad w data
    if s % every == 0 then log := log.push (s, l)
    if s < steps then
      let (o', w') := opt.step w g lr
      opt := o'
      w := w'
  return log.toList

end ProofFormer.Train

open ProofFormer ProofFormer.Backend ProofFormer.AD ProofFormer.Train ProofFormer.TensorSuite in
def main : IO UInt32 := do
  let mut failed := false
  -- 1. Forward.
  let mut fwd : Float := 0
  for seed in [0:20] do
    let blk := randBlock seed 0.5
    for x in batch seed 4 do
      let (y, _, _) := lossAndGrad blk scale x (Flat.map (fun _ => 0) x.data)
      fwd := Max.max fwd (maxDiff [N, D] (toDense (T := Flat) y) (toDense (T := Flat) (blk.run scale x)))
  IO.println s!"tape forward vs BlockT.run on Flat, 80 inputs: max diff {sci fwd}"
  failed := failed || fwd != 0
  -- 2. Gradients.
  let mut worst : Float := 0
  for seed in [0:10] do
    let blk := randBlock seed 0.5
    let teacher := randBlock (seed + 100) 1.0
    for x in batch seed 2 do
      worst := Max.max worst (gradCheck blk x (teacher.run scale x).data)
  IO.println s!"gradients vs central differences, 20 cases: max relative error {sci worst}"
  failed := failed || worst > 1e-6
  -- 3. Training.
  IO.println "\nstudent imitating a random teacher: 16 sequences of 6 tokens, d = 4, k = 3, h = 8, AdamW lr 0.01"
  let log := train 400 50 0.01
  for (s, l) in log do IO.println s!"  step {s}: loss {sci l}"
  let first := (log.head?.map (·.2)).getD 0
  let last := (log.getLast?.map (·.2)).getD 0
  let ok := last < first / 10
  IO.println s!"loss fell by a factor of {Float.round (first / last)}: {if ok then "ok" else "FAILED (want 10)"}"
  failed := failed || !ok
  return if failed then 1 else 0
