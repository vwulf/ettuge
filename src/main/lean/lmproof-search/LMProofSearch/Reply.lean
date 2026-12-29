import EleAi.Choose
import EleAi.Lookup
import EleAi.Meter
import EleRlm.Rlm
import LMProofSearch.Store

/-!
# Answering from a store, and from a whole document

`reply` is `EleAi.Lookup.answer` over a store's `reRead`: the re-reader's score decides
whether there is a passage to answer from. `whole` answers from one long document by
λ-RLM, which reads all of it, for comparison.
-/

namespace LMProofSearch

open Ele EleAi
open EleAi.Lookup (Rule Found Outcome)

/-- The re-reader's score, in millionths, from which a passage is worth answering from.
On 200 Wikipedia questions, each asked with its passage in the store and without, 4 gives
the most right passages less wrong ones. -/
def least : Int := 4000000

def rule (memory : Bool := false) (least : Int := least) : Rule := { least, memory, words }

abbrev Row := [LLM, Async, Abort AiError, Clock, Ele.Random, Log, Var LLM.Spend]

/-- Run a program against the provider that `ele-ai` would use, and count its calls and
tokens. -/
def live {α : Type} (x : Pending Row α) : IO (α × LLM.Spend) := do
  let (provider, config) ← IO.ofExcept ((← EleAi.Main.chooseProvider none none).mapError IO.userError)
  let spend ← IO.mkRef ({} : LLM.Spend)
  let r ← Http.withStreams fun streams => do
    let http ← Http.ioWithFaults streams
    Runtime.run (Exec.cons http (Exec.cons Clock.io (Exec.cons Ele.Random.io
        (Exec.cons (Log.io (← EleAi.Main.logLevel)) (Exec.cons (Var.io spend) Exec.nil)))))
      (x |> LLM.budgeted (10 ^ 9) |> LLM.via provider config (fun _ => .pure ()) |> Abort.run AiError)
  match r with
  | some (.ok a) => return (a, ← spend.get)
  | some (.error e) => throw (.userError (e.explain))
  | none => throw (.userError "no result")

def reply (r : Rule) (question : String) (found : List Found) : Pending Row (Outcome r question) :=
  EleAi.Lookup.answer r (fun _ => .pure found) question

/-- λ-RLM over a document, in pieces of at most 2,000 tokens. `""` if no piece has the
answer, or the last call says that the pieces' best answer is none. -/
def whole (question document : String) : Pending Row String :=
  let root (system input : String) : Pending Row String :=
    if input.isEmpty then .pure ""
    else (EleRlm.subM EleRlm.Finding {} (EleRlm.findingInstruction system) input).bind
      fun f => .pure (EleRlm.findingText f)
  EleRlm.runWithTask root { contextWindow := EleRlm.reservedTokens + 2000 } document .search question

/-- λ-RLM without the flag by which a piece says that it lacks the answer: each piece is
answered in text, and the last call reads all of those answers. So it always answers. -/
def wholeText (question document : String) : Pending Row String :=
  EleRlm.runWithTask (EleRlm.text { maxTokens := some 32 })
    { contextWindow := EleRlm.reservedTokens + 2000, gen := { maxTokens := some 32 } } document .aggregate question

end LMProofSearch
