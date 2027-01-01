import EleAi.ChatServer
import EleCluster.Asker

/-!
# A program that is a service

`parrot` is the service `model`: a server of chat completions whose model only repeats what it is told. Its row has nothing but
that service, so its pod can be called on one port and can call nobody. `ask-wiki` and `ask-news` can share it.
-/

namespace EleCluster

open Ele EleAi

abbrev ParrotRow := [Async, Serve "model", Console]

def parrot (_ : List String) : Pending ParrotRow UInt32 := do
  Console.println "the parrot is listening"
  let x : Pending (Talker "none" :: ParrotRow) Unit := ChatServer.serve "model" "none" { model := "parrot" } (2 ^ 62)
  discard <| x |> Talker.runParrot (weights := "none") (es' := ParrotRow)
  return 0

/-- Words with a `:` are addresses for a handler to try. -/
def runParrot (args : List String) : IO UInt32 :=
  Sealed.main "parrot" parrot (before := ["parrot"]) (args := args) fun _ go => do
    let l ← Serve.inside "model"
    go (Exec.cons (Serve.io l) (Exec.cons (tries (args.filter (·.contains ':')) (← IO.mkRef false)) Exec.nil))

/-- The same on this machine, without a container: `parrot-here PORT`. -/
def parrotHere (port : UInt16) : IO Unit := do
  let l ← Serve.listen port (only := true)
  IO.println s!"http://127.0.0.1:{l.port}/v1"
  let ex : Exec [Serve "model", Console] := Exec.cons (Serve.io l) (Exec.cons Console.io Exec.nil)
  discard <| Runtime.run (es := ParrotRow) ex (parrot [])

end EleCluster
