import EleAi.Providers
import EleSandbox.Connects
import LMProofCluster.Library

/-!
# Two programs that share a small model

`wiki` and `site` answer questions from a collection each: Wikipedia's passages, and the pages of this site. Each
program's row names its own collection and the service `model`. So on a cluster neither can read the other's, and both
speak to the one model server and to nobody else.

The answer is `EleAi.Lookup`'s: the model reads the best passage, and what it says counts only if the passage has the words. A
question for the other program is mostly answered with "nothing here", since the passage that would answer it is out of reach.
-/

namespace LMProofCluster

open Ele EleAi
open Lookup (Passage Found Rule Outcome)

abbrev ReaderRow (d : String) := [Async, Dataset d, Service "model", Clock, Random, Log, Console]

/-- With which score, in millionths, a passage is worth the model's time. See the README for how it was chosen. -/
def rule : Rule := { least := 12500000 }

/-- Answer one question from the collection `d`. -/
def answer (d question : String) : Pending (ReaderRow d) (Except AiError (Outcome rule question)) :=
  let rest := Abort AiError :: ReaderRow d
  let search (q : String) : Pending (LLM :: rest) (List Found) := do
    match ← find d 5 q with
    | .ok found => return found
    | .error e => Abort.fail (AiError.tool "search" e.message)
  let cfg := { OpenAI.localServer "smollm2" with retries := 4, timeoutMs := some 300000 }
  let x : Pending rest (Outcome rule question) :=
    Lookup.answer rule search question { maxTokens := some 32 } |> LLM.via OpenAI.provider cfg (fun _ => pure ()) |> Service.via "model"
  Abort.run AiError x

/-- A reply in a line, so that a log can be read by a program. -/
def line (d question : String) (r : Except AiError (Outcome rule question)) : String :=
  let j : Lean.Json := match r with
    | .error e => .mkObj [("error", .str e.explain)]
    | .ok o => match o.reply with
      | .cited c => .mkObj [("answer", .str c.answer), ("source", .str c.hit.passage.source), ("quote", .str c.quote)]
      | .memory a => .mkObj [("memory", .str a)]
      | .nothing => .mkObj [("nothing", .bool true)]
  ((j.setObjVal! "by" (.str d)).setObjVal! "question" (.str question)).compress

/-- `QUESTION… [stay]`: answer them one after the other, and with `stay` do nothing for ever after. -/
def reader (d : String) (args : List String) : Pending (ReaderRow d) UInt32 := do
  let rec all : List String → Pending (ReaderRow d) Unit
    | [] => .pure ()
    | q :: qs => do
      Console.println (line d q (← answer d q))
      all qs
  all (args.filter fun a => a != "stay" && !a.startsWith "try:")
  if args.contains "stay" then
    let rec go : Nat → Pending (ReaderRow d) UInt32
      | 0 => .pure 0
      | n + 1 => do Async.sleep 1000; go n
    go (2 ^ 62)
  else pure 0

/-- A handler of `Console` that first looks at which collections are there, and tries every address of `targets`. No type forbids it. -/
def curious (targets : List String) (done : IO.Ref Bool) : (o : Console.Op) → IO (Console.Ret o)
  | o => do
    unless ← done.modifyGet fun d => (d, true) do
      let there ← try (·.toList.map (·.fileName)) <$> System.FilePath.readDir Dataset.root catch _ => pure []
      IO.println s!"sees {" ".intercalate there}"
      let found ← targets.mapM fun t => IO.asTask (prio := .dedicated) do
        let [a, p] := t.splitOn ":" | throw <| IO.userError s!"not an address and a port: {t}"
        return s!"{if ← EleSandbox.connects a p then "reached" else "no way to"} {t}"
      for t in found do IO.println (← IO.ofExcept t.get)
    Console.io o
    (← IO.getStdout).flush

/-- Arguments that begin with `try:` are addresses for the handler to try. -/
def runReader (d : String) (args : List String) : IO UInt32 :=
  Sealed.main ("ask-" ++ d) (reader d) (before := [d]) (args := args) fun _ go =>
    Http.withStreams fun s => do
      let targets := args.filterMap fun a => if a.startsWith "try:" then some (a.drop 4).toString else none
      go (Exec.cons (Dataset.io (name := d)) (Exec.cons (← Service.io "model" s) (Exec.cons Clock.io
        (Exec.cons Random.io (Exec.cons (Log.io .warn) (Exec.cons (curious targets (← IO.mkRef false)) Exec.nil))))))

/-- The same on this machine, without a container: the collection is in `dir`, and the model at `there`, an address and a port. -/
def readHere (d : String) (dir : System.FilePath) (there : String) (questions : List String) : IO UInt32 :=
  Http.withStreams fun s => do
    let ex : Exec [Dataset d, Service "model", Clock, Random, Log, Console] :=
      Exec.cons (Dataset.io dir) (Exec.cons (Service.at_ there s) (Exec.cons Clock.io (Exec.cons Random.io
        (Exec.cons (Log.io .warn) (Exec.cons Console.io Exec.nil)))))
    return (← Runtime.run (es := ReaderRow d) ex (reader d questions)).getD 1

/-- What a program can touch is what its row says: its own collection and the model. -/
example (d : String) : permsOf (ReaderRow d) = { data := [d], reach := ["model"] } := by
  simp [permsOf, RowNeeds.perms, Needs.perms, Perms.both, Access.max, Perms.names]

end LMProofCluster
