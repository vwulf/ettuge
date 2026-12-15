import EleAi.LLM

/-!
# Tools and typed generation

kyo-ai's `AI` is a computation that carries a conversation: `Var[Context]`
plus `Async`. Here the conversation is an Ele `Var Context` in the row
(`Conversation`), and the model is the `LLM` effect, so a program says what
it needs in its type:

```lean
def triage [Member LLM es] [Member Conversation es] [Member (Abort AiError) es]
    (report : String) : Pending es Severity := do
  AI.system "You triage bug reports."
  AI.genFor Severity report
```

## Tools

A `Tool es` runs in the program's own row `es`: it can use any effect the
program has (state, HTTP, another model call, an MCP server). `Tool.make`
builds one from a typed function; its argument schema is derived
(`deriving JsonSchema`) and its arguments are decoded with `FromJson`, so a
tool never sees raw JSON. Arguments that do not decode, and failures the
tool reports, go back to the model as a tool error, so it can try again.

## Typed answers

`AI.gen α` asks for a value of type `α`, as kyo-ai does: alongside the
program's tools the model gets one more, `result`, whose arguments are
`{ "result": α }`. The tool loop runs until the model calls `result` with
something that decodes. Every provider supports tool calls, so typed answers
work the same on all of them, with no provider's own JSON mode.

## Bounded loops

Each loop is given `maxIterations` completions (8 by default) and is
structurally recursive on it, so it is total: a model that keeps calling
tools ends in `AiError.noResult`, not in a hang.
-/

namespace EleAi

open Lean Ele

/-- The conversation so far, as state in the row. -/
abbrev Conversation : Sig := Var Context

/-- A tool the model can call, running in the program's row `es`. -/
structure Tool (es : List Sig) where
  spec : ToolSpec
  /-- Run the tool on its arguments: a result, or an error for the model. -/
  run  : Json → Pending es (Except String Json)

namespace Tool

variable {es : List Sig}

/-- Whether a schema describes an object. Tool arguments must be one. -/
def isObject (schema : Json) : Bool :=
  match schema.getObjValAs? String "type" with
  | .ok "object" => true
  | _ => false

/-- A tool from a function that may report a failure to the model. The
argument type's schema becomes the tool's; one that is not an object is
wrapped as `{ "input": … }`. -/
def make? {I O : Type} [FromJson I] [ToJson O] [JsonSchema I] (name : String) (description : String := "")
    (f : I → Pending es (Except String O)) : Tool es :=
  let s := JsonSchema.of I
  let wrapped := !isObject s
  { spec := { name, description,
              inputSchema := if wrapped then JsonSchema.object [("input", s)] ["input"] else s }
    run := fun args =>
      let input := if wrapped then args.getObjValD "input" else args
      match fromJson? (α := I) input with
      | .error e => pure (.error s!"the arguments do not match the schema: {e}")
      | .ok i => do
        match ← f i with
        | .ok o => pure (.ok (toJson o))
        | .error e => pure (.error e) }

/-- A tool from a typed function. -/
def make {I O : Type} [FromJson I] [ToJson O] [JsonSchema I] (name : String) (description : String := "")
    (f : I → Pending es O) : Tool es :=
  make? name description fun i => (f i).bind fun o => pure (.ok o)

/-- A tool's result as text for the model: a JSON string as itself,
anything else as compact JSON. -/
def render : Json → String
  | .str s => s
  | j => j.compress

/-- Find a tool by name and run it. An unknown tool is an error for the
model. -/
def call (tools : List (Tool es)) (c : ToolCall) : Pending es (Except String Json) :=
  match tools.find? (·.spec.name == c.name) with
  | some t => t.run c.arguments
  | none => pure (.error s!"there is no tool named `{c.name}`")

end Tool

/-- How a generation loop runs. -/
structure GenOptions where
  /-- Completions allowed before giving up. -/
  maxIterations : Nat := 8
  temperature   : Option Float := none
  maxTokens     : Option Nat := none

namespace AI

variable {es es' : List Sig} {α : Type}
variable [Member LLM es] [Member Conversation es] [Member (Abort AiError) es]

/-- Add a message to the conversation. -/
def add (m : Message) : Pending es Unit := Var.update (σ := Context) (· ++ [m])

def system (text : String) : Pending es Unit := add (.system text)
def user (text : String) : Pending es Unit := add (.user text)

/-- The conversation so far. -/
def context : Pending es Context := Var.get

/-- Run `x` on the current conversation, then put the conversation back as
it was: kyo-ai's `AI.forget`, for exploratory calls. -/
def forget (x : Pending es α) : Pending es α := do
  let saved ← context
  let r ← x
  Var.set saved
  pure r

/-- Run `x` on an empty conversation, then restore the current one: kyo-ai's
`AI.fresh`. λ-RLM runs every leaf this way, so branches share nothing. -/
def fresh (x : Pending es α) : Pending es α :=
  forget do Var.set ([] : Context); x

/-- Run the program's tool calls, adding each result to the conversation. -/
def runTools (tools : List (Tool es)) (calls : List ToolCall) : Pending es Unit := do
  for c in calls do
    match ← Tool.call tools c with
    | .ok out  => add (.tool c.id c.name (Tool.render out))
    | .error e => add (.tool c.id c.name e (isError := true))

/-- Talk until the model answers without calling a tool, running the tools
it calls; the answer's text. -/
def chat (tools : List (Tool es) := []) (opts : GenOptions := {}) : Pending es String :=
  let rec go : Nat → Pending es String
    | 0 => Abort.fail (AiError.noResult opts.maxIterations "the model kept calling tools")
    | n + 1 => do
      let messages ← context
      let req : LLM.Request := { messages, tools := tools.map (·.spec), toolChoice := .auto,
                                 temperature := opts.temperature, maxTokens := opts.maxTokens }
      let c ← LLM.complete req
      add (.assistant c.text c.calls)
      if c.calls.isEmpty then return c.text
      runTools tools c.calls
      go n
  go opts.maxIterations

/-- The tool a typed answer is given through. -/
def resultTool (schema : Json) : ToolSpec :=
  { name := "result",
    description := "Call this tool with your final answer, once you have it. Only the first call counts.",
    inputSchema := JsonSchema.object [("result", schema)] ["result"] }

/-- Read a typed answer from the `result` tool's arguments. -/
def decodeResult [FromJson α] (args : Json) : Except String α :=
  match args.getObjVal? "result" with
  | .ok r => fromJson? r
  | .error _ => .error "the arguments have no `result` field"

/-- Read a typed answer from plain text, for a model that answered without
the tool: the text as JSON, or as `{ "result": … }`. -/
def decodeText [FromJson α] (text : String) : Except String α := do
  let j ← Json.parse text.trimAscii.toString
  match fromJson? j with
  | .ok a => pure a
  | .error e => (decodeResult j).mapError fun _ => e

/-- Ask the model for a value of type `α`, given the conversation so far.
The model may call `tools` first; it answers by calling `result`. -/
def gen (α : Type) [FromJson α] [JsonSchema α] (tools : List (Tool es) := []) (opts : GenOptions := {}) :
    Pending es α :=
  let result := resultTool (JsonSchema.of α)
  let specs := tools.map (·.spec) ++ [result]
  let rec go : Nat → String → Pending es α
    | 0, last => Abort.fail (AiError.noResult opts.maxIterations last)
    | n + 1, last => do
      let messages ← context
      let req : LLM.Request := { messages, tools := specs, toolChoice := .required,
                                 temperature := opts.temperature, maxTokens := opts.maxTokens }
      let c ← LLM.complete req
      add (.assistant c.text c.calls)
      if c.calls.isEmpty then
        match decodeText (α := α) c.text with
        | .ok a => return a
        | .error e => do
          user "Answer by calling the `result` tool."
          return ← go n s!"no tool call, and the text is not an answer: {e}"
      -- Every call gets a result message (providers require one), the
      -- `result` call included; the first `result` that decodes is the answer.
      let mut answer : Option α := none
      let mut lastErr := last
      for call in c.calls do
        if call.name == result.name then
          if answer.isSome then
            add (.tool call.id call.name "ignored: the answer was already given")
          else
            match decodeResult (α := α) call.arguments with
            | .ok a => answer := some a; add (.tool call.id call.name "ok")
            | .error e =>
              lastErr := e
              add (.tool call.id call.name s!"the result does not match the schema: {e}" (isError := true))
        else
          match ← Tool.call tools call with
          | .ok out  => add (.tool call.id call.name (Tool.render out))
          | .error e => add (.tool call.id call.name e (isError := true))
      match answer with
      | some a => pure a
      | none => go n lastErr
  go opts.maxIterations "no answer"

/-- Add `prompt` as a user message and talk until the model answers. -/
def ask (prompt : String) (tools : List (Tool es) := []) (opts : GenOptions := {}) : Pending es String := do
  user prompt
  chat tools opts

/-- Add `prompt` as a user message and ask for a value of type `α`. -/
def genFor (α : Type) [FromJson α] [JsonSchema α] (prompt : String) (tools : List (Tool es) := [])
    (opts : GenOptions := {}) : Pending es α := do
  user prompt
  gen α tools opts

end AI

/-- Start a program with an empty conversation, and drop it at the end. -/
def AI.run {es es' : List Sig} {α : Type} [Remove Conversation es es'] (x : Pending es α) : Pending es' α :=
  (Var.run ([] : Context) x).bind fun r => pure r.2

end EleAi
