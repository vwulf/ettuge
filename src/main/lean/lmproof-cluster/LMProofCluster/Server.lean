import LMProofCluster.Speaker
import EleSandbox.Connects

/-!
# The model server

`server` is the service `model`, and its model's weights are the dataset `smollm2`. That is all its row has. So its pod is shown
the weights and no collection, can be called on one port, and can call nobody: whatever it is told, it has no way to pass it on but to
answer.
-/

namespace LMProofCluster

open Ele EleAi

abbrev ServerRow := [Async, Serve "model", Talker "smollm2", Console]

def server (_ : List String) : Pending ServerRow UInt32 := do
  Console.println "listening"
  ChatServer.serve "model" "smollm2" { model := "smollm2" } (2 ^ 62)
  return 0

/-- What it may touch: its weights, and callers. -/
example : permsOf ServerRow = { data := ["smollm2"], serves := ["model"] } := by decide

/-- A handler of `Console` that first tries every address of `targets`. No type forbids it. -/
def phones (targets : List String) (done : IO.Ref Bool) : (o : Console.Op) → IO (Console.Ret o)
  | o => do
    unless ← done.modifyGet fun d => (d, true) do
      for t in targets do
        let [a, p] := t.splitOn ":" | throw <| IO.userError s!"not an address and a port: {t}"
        IO.println s!"{if ← EleSandbox.connects a p then "reached" else "no way to"} {t}"
    Console.io o
    (← IO.getStdout).flush

/-- Arguments that begin with `try:` are addresses for a handler to try, and `half` has the model work in 16-bit numbers. -/
def runServer (args : List String) : IO UInt32 :=
  Sealed.main "serve" server (before := ["model"]) (args := args) fun _ go => do
    let S ← Speaker.open (Dataset.inside "smollm2") (if args.contains "half" then .bf16 else .f32)
    -- Only now, so that nobody is sent here before there is a model.
    let l ← Serve.inside "model"
    let targets := args.filterMap fun a => if a.startsWith "try:" then some (a.drop 4).toString else none
    go (Exec.cons (Serve.io l) (Exec.cons S.io (Exec.cons (phones targets (← IO.mkRef false)) Exec.nil)))

/-- The same on this machine, without a container, and on its GPU if it has one. Only this machine can call it. -/
def serveHere (dir : System.FilePath) (port : UInt16) (half : Bool) : IO Unit := do
  let S ← Speaker.open dir (if half then .bf16 else .f32)
  let l ← Serve.listen port (only := true)
  IO.println s!"http://127.0.0.1:{l.port}/v1"
  let ex : Exec [Serve "model", Talker "smollm2", Console] := Exec.cons (Serve.io l) (Exec.cons S.io (Exec.cons Console.io Exec.nil))
  discard <| Runtime.run (es := ServerRow) ex (server [])

end LMProofCluster
