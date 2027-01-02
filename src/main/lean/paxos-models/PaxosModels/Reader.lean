import PaxosModels.LogRun

/-!
# Answering from the text alone

What a model is asked to do in the style `brief`, done by a program that sees what the model sees and nothing else: the message and the
note. It gives the code's answer every time (`paxos-models` checks that on whole runs), so the text has all that is needed.
-/

namespace PaxosModels

/-- What stands after `name: `, up to the full stop. -/
def field (text name : String) : Option String :=
  match text.splitOn (name ++ ": ") with
  | _ :: rest :: _ => (rest.splitOn ".").head?
  | _ => none

def readAnswer (text : String) : String :=
  let lines := text.splitOn "\n"
  let note := lines.getLastD ""
  let has := fun (s : String) => (note.splitOn s).length > 1
  let get := fun k => (field note k).getD ""
  match (((lines.headD "").splitOn ": ").getLastD "").splitOn " " with
  | ["START"] | ["TIMER"] => if has "Next number" then s!"PREPARE {get "Next number"}" else "WAIT"
  | "PROMISE" :: n :: _ => if has "MAJORITY" then s!"ACCEPT {n} {get "Value"}" else "WAIT"
  | "ACCEPTED" :: _ => if has " is CHOSEN" then s!"CHOSEN {(note.splitOn " ").headD ""}" else "WAIT"
  | ["PREPARE", n] => if has "HIGH ENOUGH" then s!"PROMISE {n} {get "Accepted before"}" else s!"REFUSE {n}"
  | ["ACCEPT", n, v] => if has "HIGH ENOUGH" then s!"ACCEPTED {n} {v}" else s!"REFUSE {n}"
  | "CHOSEN" :: _ | "REFUSE" :: _ => "WAIT"
  -- The question at the end.
  | _ => get "Chosen value"

#guard readAnswer "From agent 2: PREPARE 2\nThe number is HIGH ENOUGH. Accepted before: 1 FIG." == "PROMISE 2 1 FIG"

/-- An agent that is this program. -/
def Agent.reader : Agent := { name := "reader", hear := fun text => pure (readAnswer text), ask := fun text => pure (readAnswer text) }

/-- The same for a list of values. -/
def Log.readAnswer (text : String) : String :=
  let lines := text.splitOn "\n"
  let note := lines.getLastD ""
  let has := fun (s : String) => (note.splitOn s).length > 1
  let get := fun k => (field note k).getD ""
  match (((lines.headD "").splitOn ": ").getLastD "").splitOn " " with
  | ["START"] | ["TIMER"] => if has "Next number" then s!"PREPARE {get "Next number"}" else "WAIT"
  | "PROMISE" :: _ | ["NEXT"] => if has "MAJORITY" then s!"ACCEPT {get "Number"} {get "Entry"}" else "WAIT"
  | "ACCEPTED" :: _ => if has " is CHOSEN" then s!"CHOSEN {(note.splitOn " is ").headD ""}" else "WAIT"
  | ["PREPARE", n] => if has "HIGH ENOUGH" then s!"PROMISE {n} {get "Accepted before"}" else s!"REFUSE {n}"
  | ["ACCEPT", n, k, v] => if has "HIGH ENOUGH" then s!"ACCEPTED {n} {k} {v}" else s!"REFUSE {n}"
  | "CHOSEN" :: _ | "REFUSE" :: _ => "WAIT"
  | _ => get "Chosen values"

def Log.reader : Agent := { name := "reader", hear := fun text => pure (Log.readAnswer text), ask := fun text => pure (Log.readAnswer text) }

end PaxosModels
