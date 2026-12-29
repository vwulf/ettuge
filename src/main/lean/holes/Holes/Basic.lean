import Lean
open Lean

/-!
# Problems, answers and verdicts

A problem is a hole in a Lean file: a range of bytes to replace, the goal there,
and where the file is. An answer is a block of tactics, written as if at column
0. Everything is one JSON object per line.
-/

namespace Holes

/-- What was cut out. -/
inductive Cut where
  /-- The last step of a block of tactics. -/
  | step
  /-- A whole nested block (a case, a bullet, a `have … := by`), of two steps or more. -/
  | branch
  /-- The whole proof. -/
  | whole
  deriving ToJson, FromJson, BEq, Repr, Inhabited

/-- The level a cut starts at. Level 1 is measured, not cut: a hole that one
tactic of the fixed list closes. Level 5 is level 4 without its `lemmas`. -/
def Cut.level : Cut → Nat
  | .step => 2
  | .branch => 3
  | .whole => 4

structure Problem where
  id : String
  /-- The package's folder, and the file in it. -/
  pkg : String
  file : String
  module : String
  /-- The hash of the file's text when the problem was cut. -/
  fileHash : String
  /-- `train` or `test`, by module. -/
  split : String
  theoremName : String
  /-- Where the theorem's command starts, in bytes. -/
  cmdStart : Nat
  cmdStop : Nat
  cut : Cut
  level : Nat
  /-- The bytes an answer replaces. -/
  start : Nat
  stop : Nat
  /-- Put before the answer: `:= by` for a whole proof, whatever its style was. -/
  before : String
  /-- The column the answer's later lines are moved to. -/
  indent : Nat
  /-- The theorem as stated. -/
  statement : String
  /-- The goal at the hole, as Lean prints it. For a whole proof that was not
  written with tactics this is empty: the statement is the goal. -/
  goal : String
  /-- Theorems the removed text names. -/
  lemmas : Array String
  /-- How many tactic steps were removed (0 for a proof term). -/
  steps : Nat
  /-- The removed proof, as an answer. -/
  reference : String
  /-- Whether some tactic of the fixed list closes the hole alone, once measured. -/
  oneTactic : Option Bool := none
  deriving ToJson, FromJson, Inhabited

structure Answer where
  id : String
  /-- Whose answer it is: a model, a tactic. -/
  by_ : String := ""
  answer : String
  deriving ToJson, FromJson, Inhabited

structure Verdict where
  id : String
  by_ : String := ""
  ok : Bool
  /-- `accepted`, or the check it failed. -/
  why : String
  /-- The first line of Lean's error, if any. -/
  detail : String := ""
  ms : Nat := 0
  deriving ToJson, FromJson, Inhabited

/-- A hash that depends only on the text: FNV-1a, 64 bits. -/
def fnv (s : String) : UInt64 :=
  s.toUTF8.foldl (fun h b => (h ^^^ b.toUInt64) * 1099511628211) 14695981039346656037

def hashText (s : String) : String := String.ofList (Nat.toDigits 16 (fnv s).toNat)

/-- One module in five is held out. -/
def splitOf (module : String) : String := if (fnv module).toNat % 5 == 0 then "test" else "train"

/-- The bytes `[a, b)` of a text. -/
def slice (s : String) (a b : Nat) : String := String.Pos.Raw.extract s ⟨a⟩ ⟨b⟩

def spaces (n : Nat) : String := "".pushn ' ' n

/-- Moves every line after the first to the right by `n`. Blank lines stay blank. -/
def indentRest (n : Nat) (s : String) : String :=
  match s.splitOn "\n" with
  | [] => ""
  | l :: ls => "\n".intercalate (l :: ls.map fun l => if l.all Char.isWhitespace then l else spaces n ++ l)

/-- Moves every line after the first to the left by `n`, if they all can be. -/
def dedentRest? (n : Nat) (s : String) : Option String := do
  match s.splitOn "\n" with
  | [] => some ""
  | l :: ls =>
    let ls ← ls.mapM fun l =>
      if l.all Char.isWhitespace then some "" else
      if (l.toList.take n).all (· == ' ') && l.length ≥ n then some (String.ofList (l.toList.drop n)) else none
    some ("\n".intercalate (l :: ls))

/-- The declaration with the answer in the hole. -/
def Problem.fill (p : Problem) (src answer : String) : String :=
  slice src p.cmdStart p.start ++ p.before ++ indentRest p.indent answer ++ slice src p.stop p.cmdStop

def readLines [FromJson α] (path : System.FilePath) : IO (Array α) := do
  let mut out := #[]
  for l in ← IO.FS.lines path do
    if l.isEmpty then continue
    match Json.parse l >>= fromJson? with
    | .ok a => out := out.push a
    | .error e => throw <| IO.userError s!"{path}: {e}\n{l.take 200}"
  return out

end Holes
