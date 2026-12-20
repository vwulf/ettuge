import TileProof.Compile

/-!
`tileproof-compile DIR TOOLS…`: compile every `DIR/ttir/NAME.ttir` (as
`tileproof-check SEEDS DIR` writes them) to a cubin with no Python, into
`DIR/lean-build/`. See `TileProof.Compile`.

```
tileproof-compile DIR --triton-opt PATH --tileproof-llvm PATH --ptxas PATH --libdevice PATH
tileproof-compile --print-pipelines --ptxas PATH     # the pipelines, one per line
```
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
  let files := (← src.readDir).filter (·.fileName.endsWith ".ttir") |>.qsort (·.fileName < ·.fileName)
  IO.println s!"tileproof-compile: {files.size} kernels, sm_{o.capability}, PTX {o.ptxVersion}"
  let mut failed := 0
  for e in files do
    try
      let md ← compile tools o e.path out
      let size := (← IO.FS.readBinFile (out / s!"{md.name}.cubin")).size
      IO.println s!"  {md.name}: shared {md.shared} B, {md.numWarps} warps, cubin {size} B"
    catch err =>
      IO.eprintln s!"  {e.fileName}: {err}"
      failed := failed + 1
  if failed > 0 then
    IO.eprintln s!"{failed} kernels failed"
    return 1
  return 0
