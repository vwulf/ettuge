import TileProof

/-!
`tileproof-check [SEEDS] [DIR [TRITON_CASES]]`

Runs the ProofFormer block through the tile kernels in the interpreter for seeds
`0 … SEEDS - 1` (default 200) and compares every stage with ProofFormer's `Flat`
backend; exits non-zero if any differs by more than `1e-12`.

With `DIR`, also writes `DIR/kernels.py` (the printed Triton kernels) and
`DIR/cases.json` (the first `TRITON_CASES` cases, default 24) for
`scripts/triton-check.py`.
-/

open TileProof TileProof.Check

def tol : Float := 1e-12

def main (args : List String) : IO UInt32 := do
  let seeds := (args[0]? >>= String.toNat?).getD 200
  let dir := args[1]?
  let nTriton := (args[2]? >>= String.toNat?).getD 24
  let mut worst : List (String × Float) := []
  let mut failed := 0
  let mut forTriton : Array Case := #[]
  for s in [0:seeds] do
    match caseForSeed s with
    | .error e =>
      IO.eprintln s!"seed {s}: {e}"
      failed := failed + 1
    | .ok c =>
      if c.worst > tol then
        IO.eprintln s!"{c.label}: off by {c.worst}"
        failed := failed + 1
      for (n, e) in c.stageDiffs do
        worst := match worst.lookup n with
          | some w => worst.map fun p => if p.1 == n then (n, max w e) else p
          | none => worst ++ [(n, e)]
      if s < nTriton then forTriton := forTriton.push c
  IO.println s!"tileproof: the ProofFormer block through the tile kernels, {seeds} seeds"
  for (n, e) in worst do
    IO.println s!"  {n}: worst difference from Flat {ProofFormer.TensorSuite.sci e}"
  if let some dir := dir then
    IO.FS.createDirAll dir
    match Triton.moduleOf (kernelsOf forTriton.toList) with
    | .error e =>
      IO.eprintln s!"printing the kernels: {e}"
      return 1
    | .ok py => IO.FS.writeFile (System.FilePath.mk dir / "kernels.py") py
    let body := ",\n".intercalate (forTriton.toList.map Case.json)
    IO.FS.writeFile (System.FilePath.mk dir / "cases.json") s!"\{\"cases\": [\n{body}\n]}\n"
    IO.println s!"  wrote {(kernelsOf forTriton.toList).length} kernels and {forTriton.size} cases to {dir}"
  if failed > 0 then
    IO.eprintln s!"{failed} seeds failed"
    return 1
  IO.println "  all agree"
  return 0
