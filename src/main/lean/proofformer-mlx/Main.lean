import ProofFormerMlx
import ProofFormer.TensorSuite
import ProofFormer.Autodiff

/-!
`proofformer-mlx-check [SEEDS]`: ProofFormer's block on MLX, on the CPU in float64 and float32, and on the GPU in
float32 if there is one. Exits non-zero on a failure.

1. ProofFormer's backend suite: round trip, softmax rows, agreement with `Block.run` (the proved code),
   permutation equivariance.
2. Random widths, `d, k ≤ 40` and `h, n ≤ 48`, against ProofFormer's `Flat` backend.
3. MLX's gradient of the loss by every parameter, against ProofFormer's tape.
4. A wrong block (`min` for `max` in ReLU), which has to fail.
5. A rough timing against `Flat`.
-/

open ProofFormer ProofFormer.Backend ProofFormer.TensorSuite ProofFormer.MlxBackend MlxProof

/-- The largest difference, relative to the largest number of `b` (at least 1). -/
def relDiff (a b : FloatArray) : Float :=
  if a.size != b.size then 1e300 else
  let m := b.foldl (fun m v => max m v.abs) 1
  (List.range a.size).foldl (fun w j => let d := (a[j]! - b[j]!).abs / m; if d ≤ w then w else d) 0

def sameWorst (a b : Float) : Float := if a ≤ b then b else a

/-- MLX's block, but with `min` where ReLU has `max`. -/
def wrongRun {D : Dev} {t : DType} {d k h n : Nat} (b : BlockT (Arr D t) d k h) (scale : Float) (x : Arr D t [n, d]) : Arr D t [n, d] :=
  let y := x + mix (softmaxRows scale (scores (linear b.wq x) (linear b.wk x))) (linear b.wv x)
  let z := addBias (linear b.w₁ y) b.b₁
  y + addBias (linear b.w₂ (min z (.const 0))) b.b₂

/-- One block at random widths: the output, the gradients, and the wrong block's output, from the reference's. -/
def widths (D : Dev) (t : DType) (seed : Nat) : IO (Float × Float × Float) := do
  let g : Rng := ⟨seed.toUInt64 * 6364136223846793005 + 17⟩
  let (u, g) := g.floats 4
  let pick (x : Float) (hi : Nat) : Nat := 1 + ((x + 1) / 2 * hi.toFloat).floor.toUInt64.toNat % hi
  let (d, k, h, n) := (pick u[0]! 40, pick u[1]! 40, pick u[2]! 48, pick u[3]! 48)
  let (blk, g) := g.block d k h
  let (xs, g) := g.dense [n, d]
  let (ys, _) := g.dense [n, d]
  let scale := Float.sqrt k.toFloat
  let flat : BlockT Flat d k h := .ofBlock blk
  let target := (ofDense (T := Flat) (s := [n, d]) ys).data
  let (y, l, gs) := AD.lossAndGrad flat scale (ofDense (T := Flat) (s := [n, d]) xs) target
  let b : BlockT (Arr D t) d k h := .ofBlock blk
  let x : Arr D t [n, d] := ofDense (T := Arr D t) xs
  let (l', gs') := MlxBackend.lossAndGrad b scale x (ofDense (T := Arr D t) (s := [n, d]) ys)
  let mut far := relDiff (← l'.floats) (.mk #[l])
  for (a, b) in [(← gs'.wq.floats, gs.wq.data), (← gs'.wk.floats, gs.wk.data), (← gs'.wv.floats, gs.wv.data),
      (← gs'.w₁.floats, gs.w₁.data), (← gs'.b₁.floats, gs.b₁.data), (← gs'.w₂.floats, gs.w₂.data), (← gs'.b₂.floats, gs.b₂.data)] do
    far := sameWorst far (relDiff a b)
  return (relDiff (← (b.run scale x).floats) y.data, far, relDiff (← (wrongRun b scale x).floats) y.data)

def main (args : List String) : IO UInt32 := do
  let seeds := (args.head? >>= String.toNat?).getD 200
  let gpu ← hasGpu ()
  IO.println s!"MLX {← version ()}, {if gpu then "with a GPU" else "no GPU"}, {seeds} seeds"
  let mut ok := true
  -- MLX's float64 `exp` is right to 7 digits (`mlxproof-check`), and so the softmax is no better.
  for (name, D, t, round, tol) in [("CPU, float64", Dev.cpu, DType.f64, 0.0, 3e-7), ("CPU, float32", .cpu, .f32, 6e-8, 2e-6)]
      ++ (if gpu then [("GPU, float32", Dev.gpu, DType.f32, 6e-8, 2e-6)] else []) do
    let r := checkMany (Arr D t) seeds
    let mut (w, g, caught) := (0.0, 0.0, 0)
    for s in [0:seeds] do
      let (a, b, c) ← widths D t s
      w := sameWorst w a
      g := sameWorst g b
      if c > 1e3 * tol then caught := caught + 1
    let good := r.roundTrip ≤ round && r.softmaxSum ≤ tol && r.vsReference ≤ tol && r.equivariance ≤ tol && w ≤ tol && g ≤ 10 * tol
      && 10 * caught ≥ 9 * seeds
    ok := ok && good
    IO.println s!"{name}: {good}"
    IO.println s!"  round trip {sci r.roundTrip}, softmax rows sum to 1 within {sci r.softmaxSum}, permuted tokens {sci r.equivariance}"
    IO.println s!"  the block against Block.run (the proved code) {sci r.vsReference}, at random widths {sci w}"
    IO.println s!"  loss and all gradients against the tape {sci g}; a wrong block is caught in {caught} of {seeds}"
    IO.println s!"  50 blocks of 64 tokens: {← timeBlock (Arr D t) 50} ms, Flat {← timeBlock Flat 50} ms"
  IO.println (if ok then "all checks pass" else "FAIL")
  return if ok then 0 else 1
