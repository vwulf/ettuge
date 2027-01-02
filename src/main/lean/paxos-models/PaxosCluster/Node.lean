import EleAi.Providers
import PaxosModels.Carrier

/-!
# An agent in a pod of its own

Agent `i` is the service `agent-i`. It keeps its notes, asks the model on the service `model` what to answer, and sends the
answer only if the guard lets it through (`State.guard`). So with these agents two values are never chosen, whatever the model says
(`guarded_agreement`).

| Request | Answer |
|---|---|
| `POST /begin` `{"run"}` | `ok`, and the notes are empty |
| `POST /hear` `{"run", "turn", "line"}` | `{"said", "raw"}`: what it sends, and what the model wrote |
| `POST /ask` `{"run", "line"}` | `{"said"}`, and it remembers nothing of it |

**A lost answer.** A call may be made again, if its answer did not arrive. The agent has done what it was told by then, so it must not do it
twice: it knows the last turn's number and gives the same answer.

**A lost agent.** The notes are in memory. A pod that is started anew does not know what its predecessor promised, and a promise that is forgotten
can be broken. So it takes part in no run that it did not see begin, and answers 409. To the others it is an agent that is down.
-/

namespace PaxosCluster

open Lean (Json)
open Ele EleAi PaxosModels

/-- Print, and not only once there is a page of it: a pod's output is read while it runs. -/
def outLoud (o : Console.Op) : IO (Console.Ret o) := do
  let r ← Console.io o
  (← IO.getStdout).flush
  return r

def nodeName (i : Nat) : String := s!"agent-{i}"

abbrev NodeRow (i : Nat) := [Async, Serve (nodeName i), Service "model", Clock, Random, Log, Console]

/-- It can be called as itself, and can call the model. In particular it cannot call another agent. -/
example (i : Nat) : permsOf (NodeRow i) = { reach := ["model"], serves := [nodeName i] } := by
  simp [permsOf, RowNeeds.perms, Needs.perms, Perms.both, Access.max, Perms.names]

/-- A prompt in the templates' signs, as messages. -/
def messages (prompt : String) : List Message :=
  (prompt.splitOn "<|im_end|>\n<|im_start|>").zipIdx.map fun (x, k) =>
    if k == 0 then .system x else
    match x.splitOn "\n" with
    | "user" :: rest => .user ("\n".intercalate rest)
    | _ :: rest => .assistant ("\n".intercalate rest)
    | [] => .user x

#guard messages ("a" ++ examples [("b\nc", "d")]) == [.system "a", .user "b\nc", .assistant "d"]

/-- What an agent knows. -/
structure Mine where
  run : String
  state : State
  /-- The last turn, and what was answered. -/
  turn : Nat := 0
  answer : String := ""

/-- What the model writes, or why it wrote nothing. -/
def consult (i : Nat) (text : String) : Pending (NodeRow i) (Except AiError String) :=
  let cfg := { OpenAI.localServer "any" with retries := 6, timeoutMs := some 600000 }
  let ask : Pending (LLM :: NodeRow i) (Except AiError LLM.Completion) :=
    LLM.attempt { messages := messages (promptFor .guarded i) ++ [.user text], maxTokens := some 24 }
  -- An answer is a line.
  let line := fun (c : LLM.Completion) => ((c.text.splitOn "\n").find? fun l => l.trimAscii.toString != "").getD ""
  (ask |> LLM.via OpenAI.provider cfg (fun _ => pure ()) |> Service.via "model").bind fun r => .pure (r.map line)

/-- One turn: the new notes, and the answer. -/
def turn (i : Nat) (M : Mine) (number : Nat) (line : String) : Pending (NodeRow i) Mine := do
  let e := Event.read line
  let s := M.state.hear e
  let (raw, trouble) ← match ← consult i (s.fullNotes e ++ "\n" ++ line) with
    | .ok raw => pure (raw, Json.null)
    | .error x => pure ("", Json.str x.explain)
  let said := s.guard e (parse raw)
  let held := said != parse raw
  Console.println (Json.mkObj [("run", M.run), ("turn", number), ("heard", line), ("raw", raw), ("held", held), ("trouble", trouble)]).compress
  return { M with state := s.sent said, turn := number, answer := (Json.mkObj [("said", if said == .unreadable then "" else said.text), ("raw", raw)]).compress }

def node (i : Nat) (_ : List String) : Pending (NodeRow i) UInt32 := do
  Console.println s!"{nodeName i} is listening"
  let reply := fun (c : Serve.Call) (status : Nat) (body : String) => discard <| Serve.reply (es := NodeRow i) (nodeName i) c.id { status, body }
  let unknown := fun (c : Serve.Call) => do
    Console.println "a run that I did not see begin"
    reply c 409 "I did not see this run begin"
  let rec go : Nat → Option Mine → Pending (NodeRow i) Unit
    | 0, _ => .pure ()
    | n + 1, M => do
      let some c ← Serve.next (es := NodeRow i) (nodeName i) | return
      let j := (Json.parse c.body).toOption.getD .null
      let text := fun k => ((j.getObjValAs? String k).toOption).getD ""
      match c.path, M with
      | "/begin", _ =>
        reply c 200 "ok"
        go n (some { run := text "run", state := { me := i, value := value i } })
      | "/hear", some M | "/ask", some M =>
        if text "run" != M.run then unknown c; go n (some M) else
        if c.path == "/ask" then
          let answer ← consult i (M.state.fullNotes .timer ++ "\n" ++ text "line")
          reply c 200 (Json.mkObj [("said", answer.toOption.getD "")]).compress
          go n (some M)
        else
          let number := ((j.getObjValAs? Nat "turn").toOption).getD 0
          let M ← if number ≤ M.turn then pure M else turn i M number (text "line")
          reply c 200 M.answer
          go n (some M)
      | "/hear", none | "/ask", none => unknown c; go n none
      | _, _ => reply c 404 "begin, hear or ask"; go n M
  go (2 ^ 62) none
  return 0

def runNode (i : Nat) (args : List String) : IO UInt32 :=
  Sealed.main "paxos" (node i) (before := ["agent", toString i]) (args := args) fun _ go =>
    Http.withStreams fun s => do
      let l ← Serve.inside (nodeName i)
      go (Exec.cons (Serve.io l) (Exec.cons (← Service.io "model" s) (Exec.cons Clock.io (Exec.cons Random.io
        (Exec.cons (Log.io .warn) (Exec.cons outLoud Exec.nil))))))

end PaxosCluster
