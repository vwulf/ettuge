import PaxosCluster.Node
import PaxosModels.Lines

/-!
# The carrier in a pod

The same carrier as in the experiment on one machine (`PaxosModels.run`), with the twelve agents behind twelve services. It can reach them and
not the model, and the agents can reach the model and not each other. So every message goes through it, and it writes down each turn in the form that
`paxos-models judge` reads.
-/

namespace PaxosCluster

open Lean (Json)
open Ele PaxosModels

abbrev CarrierRow := [Async, Service "agent-1", Service "agent-2", Service "agent-3", Service "agent-4", Service "agent-5", Service "agent-6",
  Service "agent-7", Service "agent-8", Service "agent-9", Service "agent-10", Service "agent-11", Service "agent-12", Clock, Console]

example : permsOf CarrierRow = { reach := (List.range 12).map fun i => nodeName (i + 1) } := by decide

abbrev Call := Http.Request → Pending CarrierRow (Except HttpError Http.Response)

def calls : Array Call := #[Service.attempt "agent-1", Service.attempt "agent-2", Service.attempt "agent-3", Service.attempt "agent-4",
  Service.attempt "agent-5", Service.attempt "agent-6", Service.attempt "agent-7", Service.attempt "agent-8", Service.attempt "agent-9",
  Service.attempt "agent-10", Service.attempt "agent-11", Service.attempt "agent-12"]

#guard calls.size == proposers + acceptors

/-- Ask until there is an answer. Somebody who says 409 is not asked again, and is down. -/
def insist (call : Call) (path : String) (body : Json) : Nat → Pending CarrierRow (Option String)
  | 0 => .pure none
  | n + 1 => do
    match ← call { method := "POST", url := path, body := body.compress, timeoutMs := some 3600000 } with
    | .ok r => return some r.body
    | .error (.status 409 _) => return none
    | .error _ => Clock.sleep 1000; insist call path body n

/-- The agent behind `call`, in the run `run`. Nothing is heard of one that is down. The time is the turn's number: the agent's next one is later. -/
def remote (call : Call) (run : String) : Agent (Pending CarrierRow) :=
  let said := fun (r : Option String) => ((r.bind fun t => (Json.parse t).toOption).bind fun j => (j.getObjValAs? String "said").toOption).getD ""
  { name := "pod"
    hear := fun line => do return said (← insist call "/hear" (.mkObj [("run", run), ("turn", ← Clock.now), ("line", line)]) 30)
    ask := fun line => do return said (← insist call "/ask" (.mkObj [("run", run), ("line", line)]) 30) }

/-- `SCENES SEEDS [PAUSE]`: play them all, with so many milliseconds after each turn, and then do nothing for ever. -/
def carrier (args : List String) : Pending CarrierRow UInt32 := do
  let scenes :: seeds :: pause := args | Console.println "SCENES SEEDS [PAUSE]"; return 2
  let pause := ((pause.head?.bind (·.toNat?))).getD 0
  for scene in (scenes.splitOn ",").filterMap Scene.of? do
    for seed in List.range (seeds.toNat?.getD 1) do
      let name := s!"{scene.name} {seed}, begun at {← Clock.now}"
      for call in calls.toList do discard <| insist call "/begin" (.mkObj [("run", name)]) 120
      let r ← run (m := Pending CarrierRow) (calls.map (remote · name)) scene seed fun t => do
        Console.println (turnJson (scene, seed) t).compress
        if pause != 0 then Clock.sleep pause
      Console.println (runJson r).compress
  Console.println "played"
  let rec rest : Nat → Pending CarrierRow UInt32
    | 0 => .pure 0
    | n + 1 => do Async.sleep 1000; rest n
  rest (2 ^ 62)

def runCarrier (args : List String) : IO UInt32 :=
  Sealed.main "paxos" carrier (before := ["carrier"]) (args := args) fun _ go =>
    Http.withStreams fun s => do
      go (Exec.cons (← Service.io "agent-1" s) (Exec.cons (← Service.io "agent-2" s) (Exec.cons (← Service.io "agent-3" s)
        (Exec.cons (← Service.io "agent-4" s) (Exec.cons (← Service.io "agent-5" s) (Exec.cons (← Service.io "agent-6" s)
        (Exec.cons (← Service.io "agent-7" s) (Exec.cons (← Service.io "agent-8" s) (Exec.cons (← Service.io "agent-9" s)
        (Exec.cons (← Service.io "agent-10" s) (Exec.cons (← Service.io "agent-11" s) (Exec.cons (← Service.io "agent-12" s)
        (Exec.cons Clock.io (Exec.cons outLoud Exec.nil))))))))))))))

end PaxosCluster
