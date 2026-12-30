import Figures.Common

/-!
# servesim: the load of the best split over that of the best chunk size

One panel for each kind of traffic and each overhead of a pass; in it a cell for each pair
of promises.
-/

namespace Figures.SplitOrChunks

open LeanPlot

def firsts : Array Float := #[0.5, 1, 2, 5, 10]
def eachs : Array Float := #[15, 20, 30, 50, 100, 200]

/-- The kinds as the files name them, and the titles of their columns. -/
def kinds : Array (String × String) := #[
  ("documents", "documents\n8,000 in, 230 out"),
  ("coding agent, nothing in store", "coding agent, nothing in store\n22,000 in, 400 out"),
  ("coding agent, 95% in store", "coding agent, 95% in store\n22,000 in, 400 out"),
  ("chat", "chat\n1,400 in, 300 out"),
  ("reasoning", "reasoning\n1,000 in, 4,000 out")]

structure Row where
  kind : String
  split : Bool
  first : Float
  each : Float
  rate : Float

def read (path : System.FilePath) : IO (Array Row) := do
  (← readCsv path #["kind", "plan", "first", "each", "rate"]).mapM fun r => do
    return { kind := r[0]!, split := r[1]!.startsWith "split", first := ← number r[2]!, each := ← number r[3]!,
             rate := ← number r[4]! }

/-- Later files win: their kinds replace those of the files before. -/
def merge (files : Array (Array Row)) : Array Row :=
  files.foldl (init := #[]) fun old new => old.filter (fun r => !new.any (·.kind == r.kind)) ++ new

/-- Blue where chunks serve more, orange where splitting does, gray where they are equal. -/
def color (x : Float) : RGBA :=
  let gray := hex "eeeeee"
  if x < 0.5 then RGBA.lerp (hex "6faaf0") gray (2 * max 0 x) else RGBA.lerp gray (hex "f79a6b") (2 * min 1 x - 1)

/-- A cell's color and what is written in it. -/
def cell (chunks split : Float) : RGBA × String :=
  if chunks == 0 && split == 0 then (RGBA.white, "–")
  else if split == 0 then (color 0, "chunks\nonly")
  else if chunks == 0 then (color 1, "split\nonly")
  else
    let q := split / chunks
    let tenths := (q * 10).round.toUInt64.toNat
    (color (if q < 1 then q - 0.5 else 1.5 - 1 / q), s!"{tenths / 10}.{tenths % 10}")

def panel (rows : Array Row) : Axis2 := Id.run do
  let mut ax := Axis2.new |>.limits (-0.5) 5.5 (-0.5) 4.5
  for (f, y) in firsts.zipIdx do
    for (e, x) in eachs.zipIdx do
      let best := fun split => rows.foldl (init := 0.0) fun m r =>
        if r.split == split && r.first == f && r.each == e then max m r.rate else m
      let (c, s) := cell (best false) (best true)
      let (x, y) := (x.toFloat, y.toFloat)
      ax := ax.poly (points #[(x - 0.47, y - 0.46), (x + 0.47, y - 0.46), (x + 0.47, y + 0.46), (x - 0.47, y + 0.46)])
        (color := some (.solid c))
      ax := ax.text x y s (fontsize := if s.length < 4 then 9.5 else 6.5) (color := if s == "–" then soft else ink)
        (halign := .center) (valign := .middle)
  let at' := fun (n : Nat) => (Array.range n).map Nat.toFloat
  ax := { ax with xticks := .labeled (at' 6) #["15", "20", "30", "50", "100", "200"]
                  yticks := .labeled (at' 5) #["0.5", "1", "2", "5", "10"] }
  quiet 9 ax |>.mapStyle fun s =>
    { s with leftspinevisible := false, bottomspinevisible := false
             x := { s.x with gridvisible := false }, y := { s.y with gridvisible := false } }

/-- `overheads`: milliseconds a pass, and what `read` found in the files. -/
def figure (overheads : Array (Nat × Array Row)) : Figure := Id.run do
  let left := fun (text : String) (size : Float) (color : RGBA) =>
    Block.label { text, size, color, halign := 0, tellwidth := false }
  let mut fig := Figure.new (size := (1080, 490)) (theme := { figurePadding := .uniform 8 })
    |>.placeSpan 1 1 1 kinds.size
      (left "Simulated: the load that the best split of four machines carries, over that of the best chunk size" 12.5 ink)
  for ((ms, rows), i) in overheads.zipIdx do
    for ((kind, title), j) in kinds.zipIdx do
      let ax := panel (rows.filter (·.kind == kind))
      let ax := { ax with
        title := if i == 0 then title else ""
        xlabel := if i + 1 == overheads.size then "a token every … ms" else ""
        ylabel := if j == 0 then s!"{ms} ms overhead a pass\nfirst token within … s" else "" }
      fig := fig.axis (i + 2) (j + 1) (ax.mapStyle ({ · with titlesize := 9.5 }))
  let note := "Above 1 (orange) splitting serves more, below 1 (blue) chunks do. Nine in ten requests get their first token and "
    ++ "their tokens in time. –: neither plan can, at any load tried."
  return fig.placeSpan (overheads.size + 2) (overheads.size + 2) 1 kinds.size (left note 9 soft) |>.rowgap 9 |>.colgap 14

end Figures.SplitOrChunks
