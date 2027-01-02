import EleAi.ChatServer
import PaxosCluster.Node
import PaxosModels.Reader
import EleSandbox.Connects

/-!
# A pretend model

The service `model`, whose model is a program that answers from the text (`readAnswer`). With it the cluster can be checked in
a minute and without weights: everything else is as with a real one.
-/

namespace PaxosCluster

open Ele EleAi PaxosModels

abbrev PretendRow := [Async, Serve "model", Console]

/-- Answer to the last message, all in one step. -/
def pretendTalker {es : List Sig} {α : Type} (x : Pending (Talker "none" :: es) α) : Pending es α :=
  Pending.handleS (e := Talker "none") (fun (_ : Nat × List (Nat × String)) a => .pure a)
    (fun (n, texts) o k => match o with
      | .start messages _ =>
        let text := ((messages.getLast?.map (·.2)).getD "")
        let answer := if (text.splitOn question).length > 1 then (field text "Chosen value").getD "" else readAnswer text
        k (n + 1, (n, answer) :: texts) (.ok { id := n, promptTokens := 0 })
      | .steps ids => k (n, texts) (ids.map fun id => match texts.lookup id with
        | some t => .ok { text := t, ended := some "stop" }
        | none => .error "there is no such text")
      | .drop id => k (n, texts.filter (·.1 != id)) ()) (0, []) x

def pretend (_ : List String) : Pending PretendRow UInt32 := do
  Console.println "listening"
  let x : Pending (Talker "none" :: PretendRow) Unit := ChatServer.serve "model" "none" { model := "pretend" } (2 ^ 62)
  pretendTalker x
  return 0

def runPretend (args : List String) : IO UInt32 :=
  Sealed.main "paxos" pretend (before := ["pretend"]) (args := args) fun _ go => do
    go (Exec.cons (Serve.io (← Serve.inside "model")) (Exec.cons outLoud Exec.nil))

end PaxosCluster
