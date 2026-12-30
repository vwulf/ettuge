import EleAi.Providers
import EleCluster.Reader
import EleSandbox.Connects

/-!
# Two programs that share a model server

`asker d` finds the nearest rows in the dataset `d`, as `reader` does, and asks a model about
them. Its row has `d` and the service `model`, so its pod can read the one and send to the other, and
no more. It is used twice in `ele-cluster`, as `ask-wiki` and as `ask-news`: two programs with
different datasets and one model server.

The model is asked through `LLM` as anywhere else. `Service.via` is what puts it on the service.
-/

namespace EleCluster

open Ele EleAi

abbrev AskerRow (d : String) := [Async, Dataset d, Service "model", Clock, Random, Log, Console]

/-- What the model says to `text`. The URL has no meaning here but for its path. -/
def model (d : String) (stream : Bool) (text : String) : Pending (AskerRow d) (Except AiError LLM.Completion) :=
  let cfg := { OpenAI.localServer "any" with stream, retries := 2, timeoutMs := some 5000 }
  let ask : Pending (LLM :: AskerRow d) (Except AiError LLM.Completion) := LLM.attempt { messages := [.user text] }
  ask |> LLM.via OpenAI.provider cfg (fun _ => pure ()) |> Service.via "model"

/-- `ROW [stay]`: search, ask twice (once for a stream), and with `stay` do nothing for ever after. -/
def asker (d : String) (args : List String) : Pending (AskerRow d) UInt32 := do
  let row := ((args.headD "").toNat?).getD 0
  match ← search d row with
  | .error e => Console.println s!"{d}: {e.message}"; pure 1
  | .ok hits =>
    for stream in [false, true] do
      match ← model d stream s!"{d}: {say row hits}" with
      | .ok c => Console.println s!"the model{if stream then ", as a stream," else ""} says: {c.text}"
      | .error e => Console.println s!"no model: {e.explain}"
    if args.contains "stay" then
      let rec go : Nat → Pending (AskerRow d) UInt32
        | 0 => .pure 0
        | n + 1 => do Async.sleep 1000; go n
      go (2 ^ 62)
    else pure 0

/-- A handler of `Console` that first tries every address of `targets`, each once. No type forbids it. -/
def tries (targets : List String) (done : IO.Ref Bool) : (o : Console.Op) → IO (Console.Ret o)
  | o => do
    unless ← done.modifyGet fun d => (d, true) do
      let found ← targets.mapM fun t => IO.asTask (prio := .dedicated) do
        let [a, p] := t.splitOn ":" | throw <| IO.userError s!"not an address and a port: {t}"
        return s!"{if ← EleSandbox.connects a p then "reached" else "no way to"} {t}"
      for t in found do IO.println (← IO.ofExcept t.get)
    Console.io o
    (← IO.getStdout).flush

/-- Words with a `:` are addresses for the handler to try. -/
def runAsker (d : String) (args : List String) : IO UInt32 :=
  Sealed.main ("ask-" ++ d) (asker d) (before := ["ask-" ++ d]) (args := args) fun _ go =>
    Http.withStreams fun s => do
      let targets := args.filter (·.contains ':')
      go (Exec.cons (Dataset.io (name := d)) (Exec.cons (← Service.io "model" s) (Exec.cons Clock.io
        (Exec.cons Random.io (Exec.cons (Log.io .warn) (Exec.cons (tries targets (← IO.mkRef false)) Exec.nil))))))

end EleCluster
