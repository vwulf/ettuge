import PaxosModels.LogRun

/-!
# Turns and runs as lines of JSON

Each turn is a line, and after a run's turns comes a line for the run. `paxos-models judge` reads them.
-/

namespace PaxosModels

/-- A turn of the run of a scene with a seed. -/
def turnJson (r : Scene × Nat) (t : Turn) : Lean.Json := .mkObj
  [("scene", r.1.name), ("seed", r.2), ("agent", t.agent), ("name", t.name), ("event", t.event.text), ("raw", t.raw), ("said", t.said.text),
   ("due", t.due.text), ("fault", match t.fault with | some f => f.text | none => .null), ("held", match t.held with | some f => f.text | none => .null)]

/-- A run, without its turns. -/
def runJson (r : Run) : Lean.Json :=
  let v := r.verdict
  .mkObj [("scene", r.scene.name), ("seed", r.seed), ("chosen", Lean.toJson (chosen r.steps)), ("answers", Lean.toJson r.answers), ("cut", r.cut),
    ("consensus", v.consensus), ("safe", v.safe), ("turns", v.turns), ("right", v.right), ("unsafe", v.grave), ("proved", r.proved)]

/-- The same for a list of values. -/
def Log.turnJson (r : Scene × Nat) (t : Log.Turn) : Lean.Json := .mkObj
  [("scene", r.1.name), ("seed", r.2), ("agent", t.agent), ("name", t.name), ("event", t.event.text), ("raw", t.raw), ("said", t.said.text),
   ("due", t.due.text), ("fault", match t.fault with | some f => f.text | none => .null), ("held", match t.held with | some f => f.text | none => .null)]

def Log.runJson (r : Log.Run) : Lean.Json :=
  let v := r.verdict
  .mkObj [("scene", r.scene.name), ("seed", r.seed), ("lists", Lean.toJson (Log.everyPlace.map fun k => Log.chosenAt k r.steps)), ("answers", Lean.toJson r.answers), ("cut", r.cut),
    ("consensus", v.consensus), ("safe", v.safe), ("turns", v.turns), ("right", v.right), ("unsafe", v.grave), ("proved", r.proved)]

end PaxosModels
