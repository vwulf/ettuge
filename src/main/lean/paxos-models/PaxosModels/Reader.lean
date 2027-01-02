import PaxosModels.Carrier

/-!
# Answering from the text alone

What a model is asked to do behind the guard, done by a program that sees what the model sees and nothing else: the notes and the
message. It gives the code's answer every time (`paxos-models` checks that on whole runs), so the text has all that is needed.
-/

namespace PaxosModels

/-- What stands after `name: ` in the notes, up to the full stop. -/
def field (notes name : String) : Option String :=
  match notes.splitOn (name ++ ": ") with
  | _ :: rest :: _ => (rest.splitOn ".").head?
  | _ => none

def readAnswer (text : String) : String :=
  let notes := (text.splitOn "\n").headD ""
  let event := (text.splitOn "\n").getLastD ""
  let words := ((event.splitOn ": ").getLastD "").splitOn " "
  let get := fun k => (field notes k).getD ""
  let has := fun (s : String) => (notes.splitOn s).length > 1
  let unknown := get "Chosen value" == "UNKNOWN"
  match words with
  | ["START"] | ["TIMER"] => if unknown then s!"PREPARE {get "My next number"}" else "WAIT"
  | "PROMISE" :: n :: _ =>
    if n == get "My number" && get "Promises" == "ENOUGH" then
      match field notes "Value to ask for" with
      | some v => s!"ACCEPT {n} {v}"
      | none => "WAIT"
    else "WAIT"
  | ["ACCEPTED", n, v] => if n == get "My number" && get "Accepted" == "ENOUGH" && unknown then s!"CHOSEN {v}" else "WAIT"
  | ["PREPARE", n] => if has "HIGHER" then s!"PROMISE {n} {get "I accepted"}" else s!"REFUSE {n}"
  | ["ACCEPT", n, v] => if has "LOWER" then s!"REFUSE {n}" else s!"ACCEPTED {n} {v}"
  | _ => "WAIT"

#guard readAnswer "Notes: I promised: 1. I accepted: 1 FIG. Chosen value: UNKNOWN. The number is HIGHER.\nFrom agent 2: PREPARE 2" == "PROMISE 2 1 FIG"

/-- An agent that is this program. -/
def Agent.reader : Agent := { name := "reader", hear := fun text => pure (readAnswer text), ask := fun text => pure ((field text "Chosen value").getD "") }

end PaxosModels
