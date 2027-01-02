import Lean.Data.Json
import PaxosModels.Carrier

/-!
# A model in another program

For models that the Lean side cannot run yet. The program reads and writes a line of JSON at a time, as `scripts/talker.py` does, and keeps
every agent's conversation itself.
-/

namespace PaxosModels

open Lean (Json)

structure Outside where
  name : String
  say : Json → IO Json

def Outside.open (name : String) (command : String) : IO Outside := do
  let cmd :: args := command.splitOn " " | throw (.userError "no command")
  let child ← IO.Process.spawn { cmd, args := args.toArray, stdin := .piped, stdout := .piped }
  return { name, say := fun q => do
    child.stdin.putStrLn q.compress
    child.stdin.flush
    let line ← child.stdout.getLine
    if line == "" then throw (.userError s!"{name} has stopped")
    IO.ofExcept (Json.parse line) }

def Outside.agent (O : Outside) (me : Nat) (prompt : String) (thought? : String → IO Unit := fun _ => pure ()) (fresh := false) : IO Agent := do
  discard <| O.say (.mkObj [("agent", me), ("system", prompt)])
  let ask := fun (keep : Bool) (line : String) => do
    let a ← O.say (.mkObj [("agent", me), ("line", line), ("keep", keep)])
    if let .ok t := a.getObjValAs? String "thought" then thought? t
    IO.ofExcept (a.getObjValAs? String "text")
  return {
    name := O.name, hear := ask (!fresh), ask := ask false
    pick := if fresh then some fun line options => do
      IO.ofExcept ((← O.say (.mkObj [("agent", me), ("line", line), ("options", Lean.toJson options)])).getObjValAs? String "text") else none }

/-! ## The protocol in Lean, to read before the prompt -/

def protocolLean : String := include_str "Protocol.lean"
def proofLean : String := include_str "Proof.lean"
def progressLean : String := include_str "Progress.lean"

/-- A file without its proofs: of each theorem what comes before `:= by`, or before its cases. -/
def claimsOnly (text : String) : String := Id.run do
  let mut out := #[]
  let mut skip := false
  for l in text.splitOn "\n" do
    let top := l != "" && !l.startsWith " "
    if top then skip := false
    if skip then continue
    out := out.push (if l.endsWith ":= by" then (l.dropEnd 6).toString else l)
    if l.endsWith ":= by" || (l.endsWith ":=" && !l.startsWith "def") || l.startsWith "  | " then skip := l.endsWith ":= by" || l.endsWith ":="
  return "\n".intercalate out.toList

def lean? : String → Option String
  | "proofs" => some (intro ++ "\n\n".intercalate [protocolLean, proofLean, progressLean] ++ after)
  | "claims" => some (intro ++ "\n\n".intercalate [protocolLean, claimsOnly proofLean, claimsOnly progressLean] ++ after)
  | _ => none
where
  intro := "This is the Paxos protocol in Lean 4, with what is proved of it. `State.hear`, `State.answer` and `State.sent` say what an agent does, \
and what it has to remember.\n\n"
  after := "\n\nThat was the protocol in Lean. Now you take part in it yourself, and this is what you have to do."

end PaxosModels
