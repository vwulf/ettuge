import ProofFormer.Train

/-!
# Entry point for the training checks

`lake exe proofformer-train`: the tape's forward value against the block, its
gradients against central differences, then a training run (`ProofFormer.Train`).
Exits non-zero on a failure.
-/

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
