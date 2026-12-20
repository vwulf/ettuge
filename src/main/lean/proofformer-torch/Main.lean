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
3. On a Mac with Apple's GPU (roadmap phase T6): the same suite and gradients on
   MPS in Float32, against `Block.run` and against Float32 on the CPU, within
   Float32 tolerances. Skipped where libtorch reports no MPS.
4. A rough timing against the flat CPU backend. -/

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
def gradCheck (p : Placement := {}) (seed : Nat) : IO Float := do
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
  let bt : BlockT (TorchOn p) 4 3 5 := BlockT.ofBlock blk
  let q : BlockT (TorchOn p) 4 3 5 :=
    { wq := ← leaf bt.wq, wk := ← leaf bt.wk, wv := ← leaf bt.wv, w₁ := ← leaf bt.w₁,
      b₁ := ← leaf bt.b₁, w₂ := ← leaf bt.w₂, b₂ := ← leaf bt.b₂ }
  let y := q.run scale (ofDense (T := TorchOn p) (s := [6, 4]) xs)
  let tt ← ofDenseIO (s := [6, 4]) tgt p
  let diff ← y.tensor.sub tt.tensor
  let loss ← Ops.mean (← diff.mul diff) (-1)
  loss.backward
  let lossTorch := (← loss.toFloatArray)[0]!
  let gr {s : List Nat} (v : TorchOn p s) : IO FloatArray := do (← (grad v)).tensor.toFloatArray
  let pairs : List (FloatArray × FloatArray) :=
    [(← gr q.wq, gTape.wq.data), (← gr q.wk, gTape.wk.data), (← gr q.wv, gTape.wv.data),
     (← gr q.w₁, gTape.w₁.data), (← gr q.b₁, gTape.b₁.data), (← gr q.w₂, gTape.w₂.data),
     (← gr q.b₂, gTape.b₂.data), (← y.tensor.toFloatArray, yTape.data),
     (⟨#[lossTorch]⟩, ⟨#[lossTape]⟩)]
  return pairs.foldl (fun m (a, b) => max m (relDiff a b)) 0

/-- The block's output on two placements, for one seed: the largest entrywise
difference relative to the largest entry of the second's. -/
def crossCheck (p p' : Placement) (seed : Nat) : Float :=
  let g : Rng := ⟨seed.toUInt64 * 104729 + 5⟩
  let (blk, g) := g.block 4 3 5
  let (xs, _) := g.dense [6, 4]
  let out (q : Placement) : FloatArray :=
    let t : BlockT (TorchOn q) 4 3 5 := BlockT.ofBlock blk
    ⟨(Dense.toList [6, 4] (toDense (T := TorchOn q) (t.run (Float.sqrt 3)
      (ofDense (T := TorchOn q) (s := [6, 4]) xs)))).toArray⟩
  relDiff (out p) (out p')

/-- The suite, the gradients and a cross-check on one Float32 placement. Float32
keeps about seven digits (machine epsilon 1.2e-7) and the entries here are of
order one, so `tol`, about eight ulps, bounds every absolute difference in the
suite, the round trip included. -/
def float32Checks (name : String) (p : Placement) (other : Option (String × Placement)) : IO Bool := do
  let seeds := 200
  let tol := 1e-6
  let r := checkMany (TorchOn p) seeds
  IO.println s!"\n{name} backend suite: {seeds} seeds, tolerance {sci tol}"
  IO.println s!"  round trip (Float64 → Float32)  max diff {sci r.roundTrip}"
  IO.println s!"  softmax rows sum to one         max diff {sci r.softmaxSum}"
  IO.println s!"  against Block.run (proved code) max diff {sci r.vsReference}"
  IO.println s!"  permutation equivariance        max diff {sci r.equivariance}"
  let ok := r.roundTrip ≤ tol && r.softmaxSum ≤ tol && r.vsReference ≤ tol && r.equivariance ≤ tol
  IO.println (if ok then "  ok" else "  FAIL")
  let gseeds := 50
  let mut worst : Float := 0
  for s in [0:gseeds] do
    worst := max worst (← gradCheck p s)
  let gtol := 1e-5
  IO.println s!"{name} gradients against the tape: {gseeds} seeds, relative tolerance {sci gtol}"
  IO.println s!"  loss, output and all seven parameter gradients  max rel diff {sci worst}"
  let gok := worst ≤ gtol
  IO.println (if gok then "  ok" else "  FAIL")
  let mut cok := true
  if let some (oname, p') := other then
    let cs := 200
    let c := (List.range cs).foldl (fun m s => max m (crossCheck p p' s)) 0
    let ctol := 1e-6
    IO.println s!"{name} against {oname}: block output, {cs} seeds, relative tolerance {sci ctol}"
    IO.println s!"  max rel diff {sci c}"
    cok := c ≤ ctol
    IO.println (if cok then "  ok" else "  FAIL")
  return ok && gok && cok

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
    worst := max worst (← gradCheck {} s)
  let gtol := 1e-10
  IO.println s!"\nGradients, torch autograd against the tape: {gseeds} seeds, relative tolerance {sci gtol}"
  IO.println s!"  loss, output and all seven parameter gradients  max rel diff {sci worst}"
  let gok := worst ≤ gtol
  IO.println (if gok then "  ok" else "  FAIL")
  good := good && gok
  good := (← float32Checks "Float32 CPU" .cpu32 none) && good
  let mps ← Tensor.hasMps ()
  if mps then
    good := (← float32Checks "MPS (Float32)" .mps (some ("Float32 CPU", .cpu32))) && good
  else
    IO.println "\nMPS: not available here, skipped"
  IO.println "\nOne block, 64 tokens, d = 32, k = 16, h = 64, 5 runs:"
  IO.println s!"  Flat  {← timeBlock Flat 5} ms"
  IO.println s!"  Torch {← timeBlock Torch 5} ms"
  if mps then
    IO.println s!"  MPS   {← timeBlock TorchMps 5} ms"
  return if good then 0 else 1
