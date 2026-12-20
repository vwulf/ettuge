import Ele
import EleRlm.Combinators

/-!
# Task detection by TypeSafe's Jev

kyo-lambda-rlm can hand task detection to Jev (`RLM_DECIDER=jev` or
`jev-preview`), a model built for decisions that answers a choice with
calibrated probabilities instead of a completion. This is the same request
as kyo-ai's `Decider` puts on the wire, and as
`scripts/jev_detection_probe.py` (variant B2) sends: the state, the request
and a 500-character preview, as one user turn; one `choice` question; each
option described by the text that documents it on `TaskType`.

    POST https://api.typesafe.ai/v1/systemone
    {"model": "jev-latest", "state": [{"role": "user", "content": "{…}"}],
     "questions": {"q1": {"type": "choice", "instructions": "…", "criteria": {"Search": "…", …}}}}

The answer is `answers.q1.choice`, with `answers.q1.probabilities`. The key
is `TYPESAFE_API_KEY`, or the file `~/.config/typesafe/key`.

Jev is not an `LLM` call, so it is not counted in λ-RLM's call bound and
not written to a cassette: replay a Jev run with `RLM_TASK` set to the task
it detected.
-/

namespace EleRlm.Jev

open Lean (Json)
open Ele Ele.Http

structure Config where
  key   : String
  model : String := "jev-latest"
  url   : String := "https://api.typesafe.ai/v1/systemone"

/-- The option names Jev chooses among, and what each covers: the texts that
document `TaskType`'s constructors. -/
def options : List (TaskType × String × String) :=
  [(.search, "Search", "The request asks for one specific fact, value or passage that appears somewhere in the document."),
   (.classify, "Classify", "The request asks for a label on each item in the document, item by item."),
   (.aggregate, "Aggregate", "The request asks for a count, total or list gathered from across the whole document."),
   (.pairwise, "Pairwise", "The request asks about relationships between pairs of items in the document, such as matches or conflicts."),
   (.summarise, "Summarise", "The request asks for a summary or overview of the document's content as a whole."),
   (.multiHop, "MultiHop", "The request needs several facts from the document combined in a chain, where one fact leads to the next.")]

/-- The state Jev decides over, as `detectionMessage` lays it out. -/
def state (prompt si : String) : Json :=
  let preview := peek prompt 0 500
  if si.isEmpty then Json.mkObj [("document_start", .str preview), ("note", .str previewNote)]
  else Json.mkObj [("request", .str si), ("document_start", .str preview), ("note", .str previewNote)]

def body (cfg : Config) (prompt si : String) : Json :=
  let question := if si.isEmpty then detectionQuestionInDocument else detectionQuestion
  Json.mkObj [
    ("model", .str cfg.model),
    ("state", Json.arr #[Json.mkObj [("role", .str "user"), ("content", .str (state prompt si).compress)]]),
    ("questions", Json.mkObj [("q1", Json.mkObj [
      ("type", .str "choice"),
      ("instructions", .str question),
      ("criteria", Json.mkObj (options.map fun (_, name, desc) => (name, Json.str desc)))])])]

def request (cfg : Config) (prompt si : String) : Request :=
  { method := "POST", url := cfg.url, body := (body cfg prompt si).compress, timeoutMs := some 60000,
    headers := [("Content-Type", "application/json"), ("Authorization", s!"Bearer {cfg.key}")] }

/-- Jev's choice: the task, the model version that answered, and the
probability of each option. -/
structure Choice where
  task  : TaskType
  model : String
  probabilities : List (String × Float)

def parse (body : String) : Except String Choice := do
  let j ← Json.parse body
  let q ← j.getObjValD "answers" |>.getObjVal? "q1"
  let name ← q.getObjValAs? String "choice"
  let some (task, _, _) := options.find? (·.2.1 == name) | .error s!"Jev chose an unknown option {name}"
  let probs := match q.getObjValD "probabilities" with
    | .obj kvs => kvs.toList.filterMap fun (k, v) => (v.getNum?.toOption.map (k, ·.toFloat))
    | _ => []
  pure { task, model := (j.getObjValAs? String "model").toOption.getD "", probabilities := probs }

/-- Ask Jev for the task type of `si` over `prompt`. -/
def detect [Member Http es] [Member (Abort HttpError) es] (cfg : Config) (prompt si : String) :
    Pending es (Except String Choice) := do
  let r ← Http.request (request cfg prompt si)
  pure (parse r.body)

-- The request carries the state as one user turn, and all six options.
#guard ((body {key := "k"} "doc" "q").getObjValD "questions" |>.getObjValD "q1" |>.getObjValD "criteria"
  |>.getObj?.toOption.map (·.size)) == some 6
#guard (((body {key := "k"} "doc" "q").getObjValD "state").getArrVal? 0 |>.toOption
  |>.bind (·.getObjValAs? String "content" |>.toOption) |>.bind (Json.parse · |>.toOption)
  |>.bind (·.getObjValAs? String "request" |>.toOption)) == some "q"
#guard (request {key := "k"} "d" "q").headers.lookup "Authorization" == some "Bearer k"
-- Jev's answer, as the live API gave it (Dec 2026).
#guard match parse "{\"model\":\"jev-1.14.0\",\"answers\":{\"q1\":{\"type\":\"choice\",\"choice\":\"Search\",\"confidence\":1.0,\"probabilities\":{\"Search\":1.0,\"Summarise\":0.0}}}}" with
  | .ok c => c.task == .search && c.model == "jev-1.14.0" && c.probabilities.length == 2
  | .error _ => false
#guard match parse "{\"answers\":{\"q1\":{\"choice\":\"Poetry\"}}}" with
  | .ok _ => false | .error _ => true
-- Over a fake server: the request goes to Jev's URL, and its choice comes back.
#guard
  let fake : Request → Except HttpError Response := fun req =>
    if req.url == "https://api.typesafe.ai/v1/systemone" then
      .ok { status := 200, body := "{\"answers\":{\"q1\":{\"choice\":\"Summarise\",\"probabilities\":{\"Summarise\":0.9}}}}" }
    else .ok { status := 404, body := "" }
  match detect (es := [Http, Abort HttpError]) {key := "k"} "doc" "Summarise this log"
      |> Http.runWith fake |> Abort.run HttpError |> Pending.run with
  | .ok (.ok c) => c.task == .summarise
  | _ => false

end EleRlm.Jev
