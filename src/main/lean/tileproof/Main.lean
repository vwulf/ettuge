import TileProof

/-!
`tileproof-check [SEEDS] [DIR [TRITON_CASES]]`

Runs, for seeds `0 … SEEDS - 1` (default 200), the ProofFormer block through the
tile kernels and every example of the farm (`TileProof.Farm`) in the
interpreter, each against its reference; exits non-zero if anything differs by
more than `1e-12`.

With `DIR`, also writes `DIR/kernels.py` (every kernel, printed as Triton),
`DIR/ttir/NAME.ttir` (each kernel printed as Triton IR, for
`scripts/ttir-check.py`), `DIR/kernels.metal` and `DIR/kernels-fast.metal` (every
kernel printed as Metal Shading Language by each printer; `tileproof-metal`
runs them on a Mac),
`DIR/cases.json` (the first `TRITON_CASES` cases of each suite, default 24) for
`scripts/triton-check.py`, and `DIR/GALLERY.md` (CI checks it matches the
committed `GALLERY.md`).
-/

open TileProof TileProof.Check TileProof.Farm

def tol : Float := 1e-12

structure Suite where
  name : String
  gen : Nat → Except String Case

def suites : List Suite :=
  ⟨"ProofFormer block", caseForSeed⟩ :: examples.map fun e => ⟨e.name, e.gen⟩

def main (args : List String) : IO UInt32 := do
  let seeds := (args[0]? >>= String.toNat?).getD 200
  let dir := args[1]?
  let nTriton := (args[2]? >>= String.toNat?).getD 24
  let mut failed := 0
  let mut forTriton : Array Case := #[]
  let mut perSuite : List (String × Float) := []
  IO.println s!"tileproof: {suites.length} suites, {seeds} seeds each, in the Lean interpreter"
  for suite in suites do
    let mut worst : List (String × Float) := []
    for s in [0:seeds] do
      match suite.gen s with
      | .error e =>
        IO.eprintln s!"{suite.name}, seed {s}: {e}"
        failed := failed + 1
      | .ok c =>
        if c.worst > tol then
          IO.eprintln s!"{suite.name}, {c.label}: off by {c.worst}"
          failed := failed + 1
        for (n, e) in c.stageDiffs do
          worst := match worst.lookup n with
            | some w => worst.map fun p => if p.1 == n then (n, max w e) else p
            | none => worst ++ [(n, e)]
        if s < nTriton then forTriton := forTriton.push c
    let line := ", ".intercalate (worst.map fun (n, e) => s!"{n} {ProofFormer.TensorSuite.sci e}")
    IO.println s!"  {suite.name}: worst difference from the reference: {line}"
    perSuite := perSuite ++ [(suite.name, worst.foldl (fun m p => max m p.2) 0)]
  if let some dir := dir then
    IO.FS.createDirAll dir
    let ks := kernelsOf forTriton.toList
    match Triton.moduleOf ks with
    | .error e =>
      IO.eprintln s!"printing the kernels: {e}"
      return 1
    | .ok py => IO.FS.writeFile (System.FilePath.mk dir / "kernels.py") py
    match Metal.moduleOf ks with
    | .error e =>
      IO.eprintln s!"printing the kernels as Metal: {e}"
      return 1
    | .ok msl => IO.FS.writeFile (System.FilePath.mk dir / "kernels.metal") msl
    match MetalFast.moduleOf ks with
    | .error e =>
      IO.eprintln s!"printing the kernels as fast Metal: {e}"
      return 1
    | .ok msl => IO.FS.writeFile (System.FilePath.mk dir / "kernels-fast.metal") msl
    let ttirDir := System.FilePath.mk dir / "ttir"
    IO.FS.createDirAll ttirDir
    for k in ks do
      match k.ttir with
      | .error e =>
        IO.eprintln s!"printing {k.name} as TTIR: {e}"
        return 1
      | .ok ir => IO.FS.writeFile (ttirDir / s!"{k.name}.ttir") ir
    let body := ",\n".intercalate (forTriton.toList.map Case.json)
    IO.FS.writeFile (System.FilePath.mk dir / "cases.json") s!"\{\"cases\": [\n{body}\n]}\n"
    match gallery seeds perSuite with
    | .error e =>
      IO.eprintln s!"the gallery: {e}"
      return 1
    | .ok md => IO.FS.writeFile (System.FilePath.mk dir / "GALLERY.md") md
    IO.println s!"  wrote {ks.length} kernels (Python, TTIR and Metal), {forTriton.size} cases and GALLERY.md to {dir}"
  if failed > 0 then
    IO.eprintln s!"{failed} cases failed"
    return 1
  IO.println "  all agree"
  return 0
