import Lean.Data.Json

/-!
# Reading Hugging Face `config.json` files

Every architecture's `config` reads the same kinds of fields: a required
whole number or float, an optional one with a default, a string, a flag, and
the `architectures` or `model_type` it must name. These are those readers,
and `load`, which parses a file and reports which file failed.
-/

namespace LMProof.HfJson

open Lean (Json)

/-- A required whole number. -/
def nat (j : Json) (k : String) : Except String Nat :=
  (j.getObjVal? k >>= Json.getNat?).mapError (s!"{k}: " ++ ·)

/-- A required number, as a float. -/
def num (j : Json) (k : String) : Except String Float :=
  (j.getObjVal? k >>= Json.getNum?).map (·.toFloat) |>.mapError (s!"{k}: " ++ ·)

/-- A whole number, or `d` when it is missing. -/
def natD (j : Json) (k : String) (d : Nat) : Nat := (nat j k).toOption.getD d

/-- A number, or `d` when it is missing. -/
def numD (j : Json) (k : String) (d : Float) : Float := (num j k).toOption.getD d

def str? (j : Json) (k : String) : Option String := (j.getObjVal? k >>= Json.getStr?).toOption

def bool? (j : Json) (k : String) : Option Bool := (j.getObjVal? k >>= Json.getBool?).toOption

/-- A flag, or `d` when it is missing. -/
def flag (j : Json) (k : String) (d : Bool) : Bool := (bool? j k).getD d

/-- `architectures` must be exactly `[name]`. -/
def expectArch (j : Json) (name : String) : Except String Unit := do
  let arch ← (j.getObjVal? "architectures" >>= Json.getArr?)
  if arch.toList.map (·.getStr?.toOption) != [some name] then
    throw s!"architectures {j.getObjVal? "architectures" |>.toOption |>.map (·.compress)}, expected {name}"

/-- `model_type` must be `t`. -/
def expectType (j : Json) (t : String) : Except String Unit :=
  if str? j "model_type" != some t then throw s!"expected model_type {t}" else pure ()

/-- Parse the JSON file at `path` with `parse`; a failure names the file. -/
def load (parse : Json → Except String α) (path : System.FilePath) : IO α := do
  match Json.parse (← IO.FS.readFile path) >>= parse with
  | .ok c => return c
  | .error e => throw (IO.userError s!"{path}: {e}")

end LMProof.HfJson
