import Ele
import EleAi.Schema

/-!
# The `LLM` effect

The only neural operation is one completion: a conversation and the tools
the model may call go in; text, tool calls or both come out. Everything else
(typed answers, the tool loop, agents, λ-RLM's recursion) is ordinary Ele
code over this one effect.

The conversation is plain data (`Message`), independent of any provider.
Handlers translate it: `LLM.viaOpenAI`, `LLM.viaAnthropic` and
`LLM.viaGemini` (in `EleAi.Providers`) send it over `Http`; `LLM.runWith`
and `LLM.replay` answer it purely, for tests. A program that uses `LLM`
does not know which.
-/

namespace EleAi

open Lean Ele

/-- JSON shows as its compact text. -/
instance : Repr Json := ⟨fun j _ => .text j.compress⟩

/-- A tool the model asked for: which tool, with what arguments. -/
structure ToolCall where
  /-- The provider's id for the call; a tool result names it. -/
  id        : String
  name      : String
  arguments : Json
  /-- Anything the provider needs sent back with the call (Gemini's thought
  signature). Opaque to programs. -/
  extra     : Json := Json.null
  deriving Inhabited, BEq, Repr

/-- One message of a conversation. -/
inductive Message where
  | system (text : String)
  | user (text : String)
  | assistant (text : String) (calls : List ToolCall := [])
  /-- A tool's result, for the call with id `callId`. -/
  | tool (callId : String) (name : String) (result : String) (isError : Bool := false)
  deriving Inhabited, BEq, Repr

/-- A conversation, oldest message first. -/
abbrev Context := List Message

/-- What a tool is, as the model sees it. -/
structure ToolSpec where
  name        : String
  description : String := ""
  /-- The JSON Schema of the tool's arguments (an object). -/
  inputSchema : Json
  deriving Inhabited, BEq, Repr

/-- Whether the model must call a tool. -/
inductive ToolChoice where
  | auto
  /-- The model must call some tool. -/
  | required
  /-- The model must not call tools. -/
  | none
  deriving Inhabited, BEq, Repr

structure Usage where
  inputTokens  : Nat := 0
  outputTokens : Nat := 0
  deriving Inhabited, BEq, Repr

namespace LLM

/-- One completion request. Which model, and how to reach it, is the
handler's business. -/
structure Request where
  messages    : Context
  tools       : List ToolSpec := []
  toolChoice  : ToolChoice := .auto
  temperature : Option Float := none
  maxTokens   : Option Nat := none
  deriving Inhabited

/-- The model's answer. -/
structure Completion where
  text       : String := ""
  calls      : List ToolCall := []
  /-- Why the model stopped, as the provider says it. -/
  stopReason : String := ""
  usage      : Usage := {}
  deriving Inhabited, BEq, Repr

end LLM

/-- What can go wrong with an LLM. -/
inductive AiError where
  | http (error : HttpError)
  /-- The provider answered, but not in a form we could read. -/
  | badResponse (message : String)
  /-- The model did not give a usable typed answer in the iterations
  allowed. -/
  | noResult (iterations : Nat) (lastError : String)
  /-- A tool failed in a way the model cannot fix (the tool's own typed
  error, raised rather than reported to the model). -/
  | tool (name : String) (message : String)
  /-- The run's token budget is spent (`LLM.budgeted`). -/
  | budget (spent limit : Nat)
  /-- The provider failed too often lately, and calls are held back until
  `retryAtMs` (`LLM.breaker`). -/
  | circuitOpen (retryAtMs : Nat)
  deriving Repr

/-- What went wrong, for a person: plain words first. With `debug`, the raw
HTTP response follows. -/
def AiError.explain (debug : Bool := false) : AiError → String
  | .http e => e.explain debug
  | .badResponse m => s!"the provider answered, but not in a form we could read: {m}"
  | .noResult n last =>
    s!"the model gave no usable answer in {n} tries; the last problem: {last}"
  | .tool name m => s!"the tool {name} failed: {m}"
  | .budget spent limit => s!"the token budget is spent: {spent} of {limit} tokens"
  | .circuitOpen at_ =>
    s!"calls are held back after repeated failures, until {at_} ms on the run's clock"

inductive LLMOp where
  | complete : LLM.Request → LLMOp

/-- One completion, or a typed failure. -/
abbrev LLM : Sig := { Op := LLMOp, Ret := fun _ => Except AiError LLM.Completion }

namespace LLM

variable {es es' : List Sig} {α : Type}

/-- Ask for one completion; a failure comes back as a value. -/
def attempt [Member LLM es] (req : Request) : Pending es (Except AiError Completion) :=
  send LLM (.complete req)

/-- Ask for one completion; a failure is raised as `AiError`. -/
def complete [Member LLM es] [Member (Abort AiError) es] (req : Request) : Pending es Completion :=
  (attempt req).bind Abort.get

/-- Answer every request with `f`: a pure handler for tests. -/
def runWith [Remove LLM es es'] (f : Request → Except AiError Completion) (x : Pending es α) :
    Pending es' α :=
  x.handle (e := LLM) .pure (fun o k => match o with | .complete req => k (f req))

/-- Answer with `replies`, in order, and record every request. A run that
asks for more replies than there are gets an error. The requests' count is
the number of neural calls the program made, which is what λ-RLM's bounds
count. -/
def replay [Remove LLM es es'] (replies : List Completion) (x : Pending es α) :
    Pending es' (List Request × α) :=
  Pending.handleS (e := LLM) (fun (st : List Request × List Completion) a => .pure (st.1.reverse, a))
    (fun st o k => match o with
      | .complete req =>
        match st.2 with
        | r :: rest => k (req :: st.1, rest) (.ok r)
        | [] => k (req :: st.1, []) (.error (.badResponse "no more replies")))
    ([], replies) x

/-- Answer every request with `f`, and record every request: a pure model
for tests that answers by what it is asked rather than in a fixed order, so
the program may make its calls in any order. -/
def record [Remove LLM es es'] (f : Request → Except AiError Completion) (x : Pending es α) :
    Pending es' (List Request × α) :=
  Pending.handleS (e := LLM) (fun (st : List Request) a => .pure (st.reverse, a))
    (fun st o k => match o with | .complete req => k (req :: st) (f req))
    [] x

end LLM

end EleAi
