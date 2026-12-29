import LeanPlot

/-!
# What the charts share: reading CSV files, colors, and a quiet style for axes
-/

namespace Figures

open LeanPlot

/-- A color from its hex digits; magenta, which nobody can miss, if they are not. -/
def hex (s : String) : RGBA := (RGBA.ofHex? s).getD (RGBA.rgb 1 0 1)

def ink := hex "191919"
def soft := hex "666666"
def grid := hex "e7e7e7"
def border := hex "c2c2c2"
def blue := hex "257de0"
def orange := hex "f47230"

/-- The fields of a line; a quoted field can have commas in it. -/
def fields (line : String) : Array String :=
  let (done, last, _) := line.foldl (init := (#[], "", false)) fun (done, now, quoted) c =>
    if c == '"' then (done, now, !quoted)
    else if c == ',' && !quoted then (done.push now, "", false)
    else (done, now.push c, quoted)
  done.push last

/-- The rows of a CSV file with these columns, in this order. -/
def readCsv (path : System.FilePath) (columns : Array String) : IO (Array (Array String)) := do
  let lines := ((← IO.FS.readFile path).splitOn "\n").toArray.filter (· != "")
  let some head := lines[0]? | throw (IO.userError s!"{path} is empty")
  if fields head != columns then throw (IO.userError s!"{path}: the columns are {head}")
  let rows := (lines.extract 1 lines.size).map fields
  if let some bad := rows.find? (·.size != columns.size) then throw (IO.userError s!"{path}: a row is {bad}")
  return rows

/-- A number such as `12` or `12.5`. -/
def number (s : String) : IO Float := do
  let bad := IO.userError s!"not a number: {s}"
  match s.splitOn "." with
  | [a] => match a.toNat? with
    | some a => return a.toFloat
    | none => throw bad
  | [a, b] => match (a ++ b).toNat? with
    | some n => return OfScientific.ofScientific n true b.length
    | none => throw bad
  | _ => throw bad

def points (ps : Array (Float × Float)) : Pts2 := Pts2.ofArrays ⟨ps.map (·.1)⟩ ⟨ps.map (·.2)⟩

/-- Small gray labels, no ticks, and no lines around the plot. -/
def quiet (size : Float) (ax : Axis2) : Axis2 :=
  let line := fun (s : LineAxisStyle) =>
    { s with ticksvisible := false, ticklabelsize := size, ticklabelcolor := soft, labelsize := size, labelcolor := soft,
             gridcolor := grid, gridwidth := 0.8 }
  ax.mapStyle fun s =>
    { s with x := line s.x, y := line s.y, titlebold := false, titlecolor := ink, spinecolor := border, spinewidth := 0.8,
             topspinevisible := false, rightspinevisible := false }

end Figures
