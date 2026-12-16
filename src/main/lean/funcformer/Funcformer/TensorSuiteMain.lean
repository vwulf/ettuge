import Funcformer.TensorSuite

/-! `lake exe funcformer-tensor-suite`: the backend suite over 200 seeds, and a
rough timing. Kept apart from `Funcformer.TensorSuite` so other modules can import
the checks without a second `main`. -/

open Funcformer Funcformer.TensorSuite in
def main : IO UInt32 := do
  let seeds := 200
  let tol := 1e-12
  IO.println s!"Funcformer backend suite: {seeds} seeds, tolerance {sci tol}\n"
  let mut failed := false
  for (name, r) in [("Dense (reference)", checkMany (Dense Float) seeds), ("Flat (FloatArray)", checkMany Flat seeds)] do
    let ok := r.ok tol
    failed := failed || !ok
    IO.println s!"{name}: {if ok then "ok" else "FAILED"}"
    IO.println s!"  round trip max diff     {sci r.roundTrip}"
    IO.println s!"  softmax row sum - 1     {sci r.softmaxSum}"
    IO.println s!"  vs Block.run max diff   {sci r.vsReference}"
    IO.println s!"  equivariance max diff   {sci r.equivariance}"
  IO.println "\nOne block, 64 tokens, d = 32, k = 16, h = 64, 5 runs:"
  IO.println s!"  Dense {← timeBlock (Dense Float) 5} ms"
  IO.println s!"  Flat  {← timeBlock Flat 5} ms"
  return if failed then 1 else 0
