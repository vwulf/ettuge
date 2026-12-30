import Figures

/-!
`lake exe figures`: draw every chart from `data/` into the package that shows it.
`lake exe figures check`: the same, but only say whether the files there are what it draws.
-/

open Figures

def charts : IO (List (String × LeanPlot.Figure)) := do
  let overhead := fun (ms : Nat) => do
    let files ← #[s!"data/sweep-{ms}ms.csv", s!"data/sweep-{ms}ms-long.csv"].mapM fun (f : String) => SplitOrChunks.read f
    return (ms, SplitOrChunks.merge files)
  let serve ← #["data/serve-1.csv", "data/serve-2.csv"].mapM fun (f : String) => ChunkedPrefill.read f
  return [("../servesim/figures/split-or-chunks.svg", SplitOrChunks.figure #[← overhead 3, ← overhead 10]),
    ("../lmproof-kv/figures/chunked-prefill.svg", ChunkedPrefill.figure serve)]

def main (args : List String) : IO UInt32 := do
  let mut ok := true
  for (path, figure) in ← charts do
    match args with
    | [] => IO.FS.writeFile path figure.toSVG; IO.println s!"drew {path}"
    | ["check"] =>
      let same := (← IO.FS.readFile path) == figure.toSVG
      IO.println s!"{path} {if same then "is current" else "is NOT what the data gives: run `lake exe figures`"}"
      ok := ok && same
    | ["png", dir] => figure.save (System.FilePath.mk dir / ((System.FilePath.mk path).fileStem.getD "" ++ ".png"))
    | _ => IO.println "figures | figures check | figures png DIR"; return 1
  return if ok then 0 else 1
