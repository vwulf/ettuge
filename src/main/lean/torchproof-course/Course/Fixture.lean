import Lean.Data.Json
import Course.T

/-!
# The graders' values

`fixtures/export.py` ran each assignment's `w*_unittest.py` once and wrote its
`test_cases` to `fixtures/*.json`: for every test, its cases with `name`,
`input` and `expected`. A page embeds the file with `include_str` and reads
values out of it; nothing runs Python at build time.
-/

namespace Course

open Lean

/-- A fixture file, parsed. -/
def Fixture.parse (s : String) : Json :=
  match Json.parse s with
  | .ok j => j
  | .error e => panic! s!"fixture: {e}"

/-- Field `k` of an object (`null` if absent), as `j.get "k"`. -/
def _root_.Lean.Json.get (j : Json) (k : String) : Json := j.getObjValD k

namespace Fx

/-- Field `k` of an object (`null` if absent). -/
def get (j : Json) (k : String) : Json := j.getObjValD k
/-- Item `i` of an array. -/
def idx (j : Json) (i : Nat) : Json := (j.getArrVal? i).toOption.getD .null
/-- The items of an array. -/
def arr (j : Json) : Array Json := (j.getArr?).toOption.getD #[]

/-- A number (booleans read as 1 and 0). -/
def num (j : Json) : Float :=
  match j with
  | .num n => n.toFloat
  | .bool b => if b then 1 else 0
  | _ => panic! s!"fixture: not a number: {j.compress.take 60}"
def nat (j : Json) : Nat := (num j).toUInt64.toNat
def str (j : Json) : String := (j.getStr?).toOption.getD ""

/-- A nested array of numbers, as a tensor of the same shape. -/
partial def tensor (j : Json) : T :=
  let rec shapeOf (j : Json) : Array Nat :=
    match j with
    | .arr xs => #[xs.size] ++ (if h : 0 < xs.size then shapeOf xs[0] else #[])
    | _ => #[]
  let rec flat (j : Json) (acc : Array Float) : Array Float :=
    match j with
    | .arr xs => xs.foldl (fun a x => flat x a) acc
    | x => acc.push (num x)
  T.ofArray (flat j #[]) (shapeOf j)

/-- A flat list of numbers. -/
def floats (j : Json) : Array Float := (arr j).map num

/-- The case called `name` of test `test` (`tests.<test>[name = …]`). -/
def case (fx : Json) (test name : String) : Json :=
  ((arr (get (get fx "tests") test)).find? (fun c => str (get c "name") == name)).getD .null

def input (fx : Json) (test name : String) : Json := get (case fx test name) "input"
def expected (fx : Json) (test name : String) : Json := get (case fx test name) "expected"
/-- Case number `k` of test `test` (for tests whose cases share a name). -/
def caseAt (fx : Json) (test : String) (k : Nat) : Json := idx (get (get fx "tests") test) k

/-- The names of a test's cases. -/
def names (fx : Json) (test : String) : Array String :=
  (arr (get (get fx "tests") test)).map fun c => str (get c "name")

end Fx

/-- `a` and `b` agree like numpy's `isclose` (`|a - b| ≤ atol + rtol·|b|`). -/
def close (a b : Float) (rtol : Float := 1e-5) (atol : Float := 1e-8) : Bool :=
  Float.abs (a - b) ≤ atol + rtol * Float.abs b

/-- Tensors agree entrywise like numpy's `allclose`, and have the same size. -/
def allclose (a b : T) (rtol : Float := 1e-5) (atol : Float := 1e-8) : Bool :=
  a.numel == b.numel && (a.data.zip b.data).all fun (x, y) => close x y rtol atol

end Course
