import Figures.Common

/-!
# lmproof-kv: a long prompt among streams, read in chunks

On the left what each plan costs, on the right how the waits grow while the prompt is read.
-/

namespace Figures.ChunkedPrefill

open LeanPlot

/-- One plan in one file, in seconds. -/
structure Run where
  plan : String
  arrived : Float := 0
  first : Float := 0
  wrote : Array Float := #[]
  deriving Inhabited

def read (path : System.FilePath) : IO (Array Run) := do
  let mut runs : Array Run := #[]
  for r in ← readCsv path #["plan", "event", "ms"] do
    let t := (← number r[2]!) / 1000
    if runs.all (·.plan != r[0]!) then runs := runs.push { plan := r[0]! }
    let i := (runs.findIdx? (·.plan == r[0]!)).getD 0
    match r[1]! with
    | "arrived" => runs := runs.modify i ({ · with arrived := t })
    | "first" => runs := runs.modify i ({ · with first := t })
    | "wrote" => runs := runs.modify i fun run => { run with wrote := run.wrote.push t }
    | e => throw (IO.userError s!"{path}: event {e}")
  return runs

/-- The streams' waits from the prompt's arrival up to the first pass that ended after its
first token: when each ended, counted from the arrival, and how long it was. -/
def Run.waits (r : Run) : Array (Float × Float) :=
  (r.wrote.zip (r.wrote.extract 1 r.wrote.size)).filterMap fun (last, t) =>
    if t > r.arrived && last < r.first then some (t - r.arrived, t - last) else none

/-- The longest wait, and the time to the prompt's first token. -/
def Run.cost (r : Run) : Float × Float := (r.waits.foldl (fun m w => max m w.2) 0, r.first - r.arrived)

def title (text : String) (ax : Axis2) : Axis2 :=
  { ax with title := text } |>.mapStyle ({ · with titlesize := 11, titlealign := 0 })

/-- `files`: the runs of each file. The panel on the right shows the first file. -/
def figure (files : Array (Array Run)) : Figure := Id.run do
  let runs := files.flatten
  let mut a := quiet 10 (Axis2.new (xscale := .log10) (xlabel := "Longest wait of a stream between two tokens (s, log scale)")
    (ylabel := "Time to the prompt's first token (s)")) |>.limits 1 150 0 150
    |> title "Smaller chunks: shorter waits, later first token"
  a := { a with xticks := .labeled #[1, 3, 10, 30, 100] #["1", "3", "10", "30", "100"] }
  for (kind, color, marker, size, label) in [
      ("between", blue, MarkerShape.circle, 10.2, "a pass for the chunk, then one for the streams"),
      ("together", orange, .rect, 11.4, "chunk and streams in the same pass"),
      ("whole", ink, .diamond, 12.0, "whole prompt in one pass")] do
    -- One call for each point: in one call every outline is drawn over every filling.
    for (run, i) in (runs.filter (·.plan.startsWith kind)).zipIdx do
      a := a.scatterPts (points #[run.cost]) (color := some (.solid color)) (marker := marker) (markersize := size)
        (strokecolor := RGBA.white) (strokewidth := 1) (label := if i == 0 then some label else none)
  for size in ["512", "128", "32"] do
    let costs := (runs.filter (·.plan.endsWith (":" ++ size))).map Run.cost
    let top := costs.foldl (fun m c => (max m.1 c.1, max m.2 c.2)) (0, 0)
    a := a.text top.1 top.2 s!"chunks of {size}" (fontsize := 10) (color := ink) (halign := .center) (offset := (0, 8))
  let style : LegendStyle :=
    { margin := .uniform 4, framevisible := false, labelsize := 9, labelcolor := soft, patchsize := (14, 14) }
  a := { a with legend := some { halign := 0, valign := 0, style } }
  let mut b := quiet 10 (Axis2.new (xlabel := "Time since the prompt arrived (s)")
    (ylabel := "Wait of a stream for its next token (s)")) |>.limits 0 160 0 18
    |> title "With a fixed chunk size the waits keep growing"
  for (size, color) in [("512", hex "84b9f3"), ("128", blue), ("32", hex "0f4a96")] do
    let some run := (files[0]?.getD #[]).find? (·.plan == s!"between:{size}") | continue
    -- The last wait has only what was left of the prompt in it.
    let waits := run.waits.pop
    let some last := waits.back? | continue
    b := b.linesPts (points waits) (color := some (.solid color)) (linewidth := 2)
    if waits.size < 40 then b := b.scatterPts (points waits) (color := some (.solid color)) (markersize := 5.7)
    b := b.text last.1 last.2 s!"chunks of {size}" (fontsize := 10) (color := ink) (valign := .middle) (offset := (6, 0))
  return Figure.new (size := (792, 331)) (theme := { figurePadding := .uniform 8 }) |>.axis 1 1 a |>.axis 1 2 b |>.colgap 24

end Figures.ChunkedPrefill
