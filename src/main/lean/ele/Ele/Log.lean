import Ele.Row
import Lean.Data.Json

/-!
# Log: structured logging as an effect

Kyo's `Log`, ZIO's `ZIO.log` with annotations. An entry is a level, a
message and structured fields (provider, model, tokens, latency, ...), so a
log can be read by a program as well as by a person.

Three handlers:

- `Log.run` collects the entries, for tests.
- `Log.runDiscard` drops them.
- `Log.io` (in `Ele.Runtime`) writes each entry as one JSON line, to
  standard error by default, so a run's log can be piped into `jq` or kept as
  a file and read back.
-/

namespace Ele

open Lean (Json)

inductive Log.Level where
  | debug | info | warn | error
  deriving Repr, BEq, Inhabited, DecidableEq

namespace Log.Level

def rank : Level → Nat
  | .debug => 0 | .info => 1 | .warn => 2 | .error => 3

def name : Level → String
  | .debug => "debug" | .info => "info" | .warn => "warn" | .error => "error"

end Log.Level

/-- One log entry. -/
structure Log.Entry where
  level   : Log.Level
  message : String
  fields  : List (String × Json) := []
  deriving Inhabited, BEq

inductive LogOp where
  | write : Log.Entry → LogOp

abbrev Log : Sig := { Op := LogOp, Ret := fun _ => Unit }

namespace Log
variable {es es' : List Sig} {α : Type}

/-- Write an entry. -/
def write [Member Log es] (e : Entry) : Pending es Unit := send Log (.write e)

def debug [Member Log es] (msg : String) (fields : List (String × Json) := []) : Pending es Unit :=
  write { level := .debug, message := msg, fields }

def info [Member Log es] (msg : String) (fields : List (String × Json) := []) : Pending es Unit :=
  write { level := .info, message := msg, fields }

def warn [Member Log es] (msg : String) (fields : List (String × Json) := []) : Pending es Unit :=
  write { level := .warn, message := msg, fields }

def error [Member Log es] (msg : String) (fields : List (String × Json) := []) : Pending es Unit :=
  write { level := .error, message := msg, fields }

/-- Collect the entries, in the order they were written. -/
def run [Remove Log es es'] (x : Pending es α) : Pending es' (List Entry × α) :=
  Pending.handleS (e := Log) (fun acc a => .pure (acc.reverse, a))
    (fun acc o k => match o with | .write e => k (e :: acc) ()) [] x

/-- Drop the entries. -/
def runDiscard [Remove Log es es'] (x : Pending es α) : Pending es' α :=
  x.handle (e := Log) .pure (fun o k => match o with | .write _ => k ())

/-- An entry as one JSON object: `level`, `msg`, then its fields, with any
extra fields (a timestamp) first. -/
def Entry.toJson (e : Entry) (extra : List (String × Json) := []) : Json :=
  Json.mkObj (extra ++ [("level", .str e.level.name), ("msg", .str e.message)] ++ e.fields)

/-- Law: collecting keeps each entry, in order. -/
theorem run_write_bind [Remove Log es es'] (e : Entry) (k : Unit → Pending es α) :
    run ((write e).bind k) =
      Pending.handleS (e := Log) (fun acc a => .pure (acc.reverse, a))
        (fun acc o k => match o with | .write e => k (e :: acc) ()) [e] (k ()) :=
  Pending.handleS_send_bind (e := Log) [] (.write e) k _ _

end Log
end Ele
