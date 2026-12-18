import Course.T

/-!
# A small data frame

The course reads CSV files with pandas and then only ever takes whole numeric
columns out (`df['TV']`, `df.price_supplier_a_dollars_per_item`). `Frame` does
that and nothing more: named columns of numbers, read from CSV text, each column
available as a tensor. Columns that do not parse as numbers (dates) are kept as
text.
-/

namespace Course

structure Frame where
  names : Array String
  cells : Array (Array String)   -- columns of raw text
  deriving Inhabited

namespace Frame

/-- Parse a decimal number such as `230.1`, `-3`, `1e-5`. -/
def parseFloat? (s : String) : Option Float :=
  let s := s.trimAscii.toString
  let (neg, s) := if s.startsWith "-" then (true, (s.drop 1).toString) else (false, s)
  let (mant, ex) := match s.splitOn "e" with
    | [m, e] => (m, e.toInt?)
    | _ => match s.splitOn "E" with
      | [m, e] => (m, e.toInt?)
      | _ => (s, some 0)
  match ex with
  | none => none
  | some ex =>
    let (ip, fp) := match mant.splitOn "." with
      | [i] => (i, "")
      | [i, f] => (i, f)
      | _ => ("x", "")
    if (ip.isEmpty && fp.isEmpty) || !(ip ++ fp).all Char.isDigit then none else
    let digits := (ip ++ fp).foldl (fun n c => n * 10 + (c.toNat - '0'.toNat)) 0
    let e : Int := ex - fp.length
    let v := if e ≥ 0 then (digits * 10 ^ e.toNat).toFloat
      else Float.ofScientific digits true (-e).toNat
    some (if neg then -v else v)

/-- Read CSV text with a header row (no quoting: the course's files need none). -/
def ofCsv (text : String) : Frame :=
  let lines := (text.splitOn "\n").map (·.trimAscii.toString) |>.filter (!·.isEmpty)
  match lines with
  | [] => default
  | header :: rows =>
    let names := (header.splitOn ",").toArray
    let rows := rows.toArray.map fun r => (r.splitOn ",").toArray
    { names, cells := (Array.range names.size).map fun j => rows.map (·[j]!) }

def nrows (f : Frame) : Nat := (f.cells[0]?.map (·.size)).getD 0

/-- A numeric column, as numbers. -/
def floats (f : Frame) (name : String) : Array Float :=
  match f.names.idxOf? name with
  | some j => f.cells[j]!.map fun s => (parseFloat? s).getD (0/0)
  | none => panic! s!"Frame: no column {name}"

/-- A numeric column, as a vector. -/
def col (f : Frame) (name : String) : T := T.vec (f.floats name)

/-- The columns whose every cell is a number. -/
def numeric (f : Frame) : Array String :=
  (f.names.zip f.cells).filterMap fun (n, c) => if c.all (fun s => (parseFloat? s).isSome) then some n else none

end Frame
end Course
