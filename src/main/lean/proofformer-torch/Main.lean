import ProofFormerTorch
import ProofFormer.TensorSuite
import ProofFormer.Autodiff

/-! `proofformer-torch-check`: the torch backend (`ProofFormer.TorchBackend`)
against the proved reference. Exits non-zero on a failure.

1. The backend suite of `ProofFormer.TensorSuite` over 200 seeds: round trip,
   softmax rows, agreement with `Block.run` (the code the theorems are about),
   permutation equivariance.
2. Gradients: the mean squared error of one block, differentiated by torch's
   autograd, against ProofFormer's own tape (`ProofFormer.AD.lossAndGrad`).
3. A rough timing against the flat CPU backend. -/

open ProofFormer ProofFormer.Backend ProofFormer.TensorSuite ProofFormer.TorchBackend TorchProof

/-- The largest entrywise difference, relative to the largest entry of `b`. -/
def relDiff (a b : FloatArray) : Float := Id.run do
  let mut d : Float := 0
  let mut m : Float := 1e-300
  for i in [0:b.size] do
    d := max d (Float.abs (a[i]! - b[i]!))
    m := max m (Float.abs b[i]!)
  return if a.size == b.size then d / m else 1e300

/-- Torch's gradients of the block's loss against the tape's, for one seed:
the largest relative difference over the loss, the output and every parameter. -/
def gradCheck (seed : Nat) : IO Float := do
  let g : Rng := ⟨seed.toUInt64 * 7919 + 3⟩
  let (blk, g) := g.block 4 3 5
  let (xs, g) := g.dense [6, 4]
  let (tgt, _) := g.dense [6, 4]
  let scale := Float.sqrt 3
  let target : FloatArray := ⟨(Dense.toList [6, 4] tgt).toArray⟩
  -- The tape.
  let bf : BlockT Flat 4 3 5 := BlockT.ofBlock blk
  let (yTape, lossTape, gTape) := AD.lossAndGrad bf scale (ofDense (T := Flat) (s := [6, 4]) xs) target
  -- Torch: the same block with every parameter a leaf that requires gradients.
  let bt : BlockT Torch 4 3 5 := BlockT.ofBlock blk
  let p : BlockT Torch 4 3 5 :=
    { wq := ← leaf bt.wq, wk := ← leaf bt.wk, wv := ← leaf bt.wv, w₁ := ← leaf bt.w₁,
      b₁ := ← leaf bt.b₁, w₂ := ← leaf bt.w₂, b₂ := ← leaf bt.b₂ }
  let y := p.run scale (ofDense (T := Torch) (s := [6, 4]) xs)
  let tt ← Tensor.ofFloatArray target #[6, 4]
  let diff ← y.tensor.sub tt
  let loss ← Ops.mean (← diff.mul diff) (-1)
  loss.backward
  let lossTorch := (← loss.toFloatArray)[0]!
  let gr {s : List Nat} (v : Torch s) : IO FloatArray := do (← (grad v)).tensor.toFloatArray
  let pairs : List (FloatArray × FloatArray) :=
    [(← gr p.wq, gTape.wq.data), (← gr p.wk, gTape.wk.data), (← gr p.wv, gTape.wv.data),
     (← gr p.w₁, gTape.w₁.data), (← gr p.b₁, gTape.b₁.data), (← gr p.w₂, gTape.w₂.data),
     (← gr p.b₂, gTape.b₂.data), (← y.tensor.toFloatArray, yTape.data),
     (⟨#[lossTorch]⟩, ⟨#[lossTape]⟩)]
  return pairs.foldl (fun m (a, b) => max m (relDiff a b)) 0

def main : IO UInt32 := do
  let mut good := true
  let seeds := 200
  let tol := 1e-12
  let r := checkMany Torch seeds
  IO.println s!"Torch backend suite: {seeds} seeds, tolerance {sci tol}"
  IO.println s!"  round trip                      max diff {sci r.roundTrip}"
  IO.println s!"  softmax rows sum to one         max diff {sci r.softmaxSum}"
  IO.println s!"  against Block.run (proved code) max diff {sci r.vsReference}"
  IO.println s!"  permutation equivariance        max diff {sci r.equivariance}"
  let ok := r.ok tol
  IO.println (if ok then "  ok" else "  FAIL")
  good := good && ok
  let gseeds := 50
  let mut worst : Float := 0
  for s in [0:gseeds] do
    worst := max worst (← gradCheck s)
  let gtol := 1e-10
  IO.println s!"\nGradients, torch autograd against the tape: {gseeds} seeds, relative tolerance {sci gtol}"
  IO.println s!"  loss, output and all seven parameter gradients  max rel diff {sci worst}"
  let gok := worst ≤ gtol
  IO.println (if gok then "  ok" else "  FAIL")
  good := good && gok
  IO.println "\nOne block, 64 tokens, d = 32, k = 16, h = 64, 5 runs:"
  IO.println s!"  Flat  {← timeBlock Flat 5} ms"
  IO.println s!"  Torch {← timeBlock Torch 5} ms"
  return if good then 0 else 1
