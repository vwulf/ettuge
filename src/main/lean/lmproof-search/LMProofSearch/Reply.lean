import EleAi.Choose
import EleAi.Lookup
import EleAi.Meter
import EleRlm.Rlm
import LMProofSearch.Store

/-!
# Answering from a store, and from a whole document

`reply` is `EleAi.Lookup.answer` over a store's `read`: the two readers' score decides
whether there is a passage to answer from. `whole` answers from one long document by
λ-RLM, which reads all of it, for comparison.
-/

namespace LMProofSearch

open Ele EleAi
open EleAi.Lookup (Rule Found Outcome)

/-- The score of `Store.read`, in millionths, from which a passage is worth answering
from. On 200 Wikipedia questions and 79 of them asked in other words, it cites no more
passages when the right one is not in the store than the re-reader alone did from 4. -/
def least : Int := 5000000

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

/-- λ-RLM's tree with the short question that `reply` asks, in place of λ-RLM's own
instructions and typed answers, which small models follow badly: the document in pieces of
at most `tokens` tokens, an answer from each, and one more read from those answers. It
always answers. -/
def wholePlain (tokens : Nat) (question document : String) : Pending Row String :=
  let ask (text : String) : Pending Row String :=
    EleAi.Lookup.say { maxTokens := some 32 } (EleAi.Lookup.fromText question text)
  let most := tokens * EleRlm.charsPerToken
  let tree := EleRlm.build 2 most document.toList
  (EleRlm.mapTreeWith (m := Pending Row) (fun | .leaf _ _ piece => ask piece | .synth _ parts => .pure parts)
    (·.mapM id) .merge most false 0 0 tree).bind fun answers =>
  match tree with
  | .leaf _ => .pure answers
  | .node _ => ask answers

end LMProofSearch
