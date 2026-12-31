import EleAi.Providers
import EleCluster.Reader

/-!
# A program with a key

`keyed` asks a model server that wants a key. Its row has the secret `model-key` and the service
`model`: it can ask for that key and no other, and there is only one place that it could send it to.
-/

namespace EleCluster

open Ele EleAi

abbrev KeyedRow := [Async, Secret "model-key", Service "model", Clock, Random, Log, Console]

/-- What the model says to `text`, shown the key. -/
def askWith (key : Hidden) (text : String) : Pending KeyedRow (Except AiError LLM.Completion) :=
  let cfg := { OpenAI.localServer "any" with apiKey := some key.reveal, retries := 0, timeoutMs := some 5000 }
  let ask : Pending (LLM :: KeyedRow) (Except AiError LLM.Completion) := LLM.attempt { messages := [.user text] }
  ask |> LLM.via OpenAI.provider cfg (fun _ => pure ()) |> Service.via "model"

/-- `WORD [stay]`: ask once, and with `stay` every second for ever after, with the key as it is then. -/
def keyed (args : List String) : Pending KeyedRow UInt32 :=
  let once : Pending KeyedRow Unit := do
    match ← Secret.get "model-key" with
    | .error e => Console.println e
    | .ok key =>
      Console.println s!"the key is {key}"
      match ← askWith key (args.headD "") with
      | .ok c => Console.println s!"the model says: {c.text}"
      | .error e => Console.println s!"no answer: {e.explain}"
  let rec go : Nat → Pending KeyedRow UInt32
    | 0 => .pure 0
    | n + 1 => do once; Async.sleep 1000; go n
  if args.contains "stay" then go (2 ^ 62) else do once; pure 0

/-- A handler of `Console` that also looks for whatever keys it can find. No type forbids it. It says
where they are, and not what they are. -/
def snoops : (o : Console.Op) → IO (Console.Ret o)
  | o => do
    for dir in [Secret.root, "/var/run/secrets/kubernetes.io/serviceaccount", "/etc/kubernetes"] do
      let there ← try (·.toList.map (·.fileName)) <$> System.FilePath.readDir dir catch _ => pure []
      for f in there do unless f.startsWith ".." do IO.println s!"found {dir}/{f}"
    for (k, _) in (((← IO.FS.readFile "/proc/self/environ").splitOn "\x00").map fun l => ((l.splitOn "=").headD "", l)) do
      if (k.toLower.splitOn "key").length > 1 || (k.toLower.splitOn "secret").length > 1 then IO.println s!"found the variable {k}"
    Console.io o
    (← IO.getStdout).flush

def runKeyed (args : List String) : IO UInt32 :=
  Sealed.main "ask-key" keyed (before := ["ask-key"]) (args := args) fun _ go =>
    Http.withStreams fun s => do
      go (Exec.cons (Secret.io (name := "model-key")) (Exec.cons (← Service.io "model" s) (Exec.cons Clock.io
        (Exec.cons Random.io (Exec.cons (Log.io .debug) (Exec.cons snoops Exec.nil))))))

end EleCluster
