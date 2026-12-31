import TileProof.Compile

/-!
`tileproof-compile DIR TOOLS…`: compile every `DIR/ttir/NAME.ttir` (as
`tileproof-check SEEDS DIR` writes them) to a cubin with no Python, into
`DIR/lean-build/`. See `TileProof.Compile`.

```
tileproof-compile DIR --triton-opt PATH --tileproof-llvm PATH --ptxas PATH --libdevice PATH
tileproof-compile DIR --list FILE …                  # only those named in FILE
tileproof-compile --print-pipelines --ptxas PATH     # the pipelines, one per line
```

Each line of `FILE` is `NAME W` (as `tileproof-cuda print` writes them): the
kernel `NAME` for `W` warps, written as `NAME@wW.…`, where `tileproof-cuda` looks
for it.
-/

open TileProof.Compile

def argOf (args : List String) (flag : String) : Option String :=
  match args.dropWhile (· != flag) with
  | _ :: v :: _ => some v
  | _ => none

def main (args : List String) : IO UInt32 := do
  let need (flag : String) : IO String := do
    let some v := argOf args flag | throw <| IO.userError s!"missing {flag} PATH"
    return v
  if args.contains "--print-pipelines" then
    let ptxas ← need "--ptxas"
    let o ← optionsFor { tritonOpt := "", tileproofLlvm := "", ptxas, libdevice := "" }
    IO.println s!"make_ttir {ttirPipeline}"
    match ttgirPipeline o with
    | .ok p => IO.println s!"make_ttgir {p}"
    | .error e => throw <| IO.userError e
    IO.println s!"make_llir {llirPipeline o}"
    return 0
  let some dir := args.head? | throw <| IO.userError "usage: tileproof-compile DIR …"
  let tritonOpt ← need "--triton-opt"
  let tileproofLlvm ← need "--tileproof-llvm"
  let ptxas ← need "--ptxas"
  let libdevice ← need "--libdevice"
  let tools : Tools := { tritonOpt, tileproofLlvm, ptxas, libdevice }
  let o ← optionsFor tools
  let src := System.FilePath.mk dir / "ttir"
  let out := System.FilePath.mk dir / "lean-build"
  -- Each kernel's name, the name of what it compiles to, and its warps.
  let mut jobs : Array (String × String × Nat) := #[]
  match argOf args "--list" with
  | some file =>
    for line in (← IO.FS.lines file) do
      match line.splitOn " " with
      | [name, w] =>
        let some n := w.toNat? | throw <| IO.userError s!"{file}: no number of warps in '{line}'"
        jobs := jobs.push (name, s!"{name}@w{n}", n)
      | _ => throw <| IO.userError s!"{file}: expected 'NAME WARPS', found '{line}'"
  | none =>
    let files := (← src.readDir).filter (·.fileName.endsWith ".ttir")
      |>.qsort (·.fileName < ·.fileName)
    jobs := files.map fun e =>
      let name := (System.FilePath.mk e.fileName).fileStem.getD e.fileName
      (name, name, o.numWarps)
  IO.println s!"tileproof-compile: {jobs.size} kernels, sm_{o.capability}, PTX {o.ptxVersion}"
  let mut failed := 0
  for (name, stem, numWarps) in jobs do
    try
      let md ← compile tools { o with numWarps } (src / s!"{name}.ttir") out (some stem)
      let size := (← IO.FS.readBinFile (out / s!"{stem}.cubin")).size
      IO.println s!"  {stem}: shared {md.shared} B, {md.numWarps} warps, cubin {size} B"
    catch err =>
      IO.eprintln s!"  {stem}: {err}"
      failed := failed + 1
  if failed > 0 then
    IO.eprintln s!"{failed} kernels failed"
    return 1
  return 0
