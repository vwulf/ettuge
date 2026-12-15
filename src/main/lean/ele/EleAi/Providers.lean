import EleAi.Provider

/-!
# Three wire formats

- **OpenAI-compatible chat completions** (`/chat/completions`): OpenAI, and
  the local servers that copy its API: llama-server (for Liquid's LFM
  models), Ollama, vLLM, LM Studio, OpenRouter.
- **Anthropic messages** (`/messages`).
- **Gemini** (`models/{model}:generateContent`).

Each is a `Provider`: pure functions from Ele's `Message`s to the wire
format and back. `Tests.lean` checks them against fixed responses, with no
network.
-/

namespace EleAi

open Lean Ele

/-! ## OpenAI-compatible -/

namespace OpenAI

def toolChoice : ToolChoice → Json
  | .auto => "auto"
  | .required => "required"
  | .none => "none"

def message : Message → Json
  | .system t => J.obj [("role", "system"), ("content", .str t)]
  | .user t => J.obj [("role", "user"), ("content", .str t)]
  | .assistant t calls => J.obj [
      ("role", "assistant"),
      ("content", if t.isEmpty && !calls.isEmpty then Json.null else .str t),
      ("tool_calls", if calls.isEmpty then Json.null else Json.arr (calls.map fun c => Json.mkObj [
        ("id", .str c.id), ("type", "function"),
        ("function", Json.mkObj [("name", .str c.name), ("arguments", .str c.arguments.compress)])]).toArray)]
  | .tool id _ result _ => J.obj [("role", "tool"), ("tool_call_id", .str id), ("content", .str result)]

def body (cfg : ProviderConfig) (req : LLM.Request) (stream : Bool) : Json :=
  let hasTools := !req.tools.isEmpty
  J.obj [
    ("model", .str cfg.model),
    ("messages", Json.arr (req.messages.map message).toArray),
    ("tools", if hasTools then Json.arr (req.tools.map fun t => Json.mkObj [("type", "function"),
      ("function", Json.mkObj [("name", .str t.name), ("description", .str t.description),
        ("parameters", t.inputSchema)])]).toArray else Json.null),
    ("tool_choice", if hasTools then toolChoice req.toolChoice else Json.null),
    ("temperature", J.opt req.temperature),
    ("max_tokens", J.opt req.maxTokens),
    ("stream", if stream then true else Json.null),
    ("stream_options", if stream then Json.mkObj [("include_usage", true)] else Json.null)]

def request (cfg : ProviderConfig) (req : LLM.Request) (stream : Bool) : Http.Request :=
  { method := "POST", url := cfg.baseUrl ++ "/chat/completions",
    headers := [("Content-Type", "application/json")] ++
      (cfg.apiKey.map fun k => ("Authorization", s!"Bearer {k}")).toList ++ cfg.headers,
    body := (body cfg req stream).compress }

def usage (j : Json) : Usage :=
  { inputTokens := J.nat j "prompt_tokens", outputTokens := J.nat j "completion_tokens" }

def parse (body : String) : Except String LLM.Completion := do
  let j ← Json.parse body
  let some choice := (J.arr j "choices").head? | throw s!"no choices in: {body.take 300}"
  let msg := J.get choice "message"
  let calls := (J.arr msg "tool_calls").map fun c =>
    let f := J.get c "function"
    { id := J.str c "id", name := J.str f "name", arguments := StreamAcc.parseArgs (J.str f "arguments") : ToolCall }
  pure { text := J.str msg "content", calls, stopReason := J.str choice "finish_reason",
         usage := usage (J.get j "usage") }

/-- One streamed chunk: text in `delta.content`, tool calls in pieces under
`delta.tool_calls[].index`, and `[DONE]` at the end. -/
def feed (acc : StreamAcc) (ev : Sse.Event) : StreamAcc × String :=
  if ev.data.trimAscii == "[DONE]".toSlice then ({ acc with done := true }, "") else
  match Json.parse ev.data with
  | .error e => ({ acc with error := some s!"bad event: {e}" }, "")
  | .ok j =>
    if J.get j "error" != Json.null then ({ acc with error := some (J.get j "error").compress }, "") else
    let acc := if J.get j "usage" != Json.null then { acc with usage := usage (J.get j "usage") } else acc
    match (J.arr j "choices").head? with
    | none => (acc, "")
    | some choice =>
      let delta := J.get choice "delta"
      let text := J.str delta "content"
      let acc := (J.arr delta "tool_calls").foldl (init := acc) fun acc c =>
        let f := J.get c "function"
        acc.updateCall (J.nat c "index") fun p =>
          { p with id := if (J.str c "id").isEmpty then p.id else J.str c "id",
                   name := p.name ++ J.str f "name", args := p.args ++ J.str f "arguments" }
      let acc := { acc with text := acc.text ++ text,
                            stop := if (J.str choice "finish_reason").isEmpty then acc.stop else J.str choice "finish_reason" }
      (acc, text)

def provider : Provider := { name := "openai", request, parse, feed }

/-- OpenAI's own API. -/
def config (apiKey model : String) : ProviderConfig :=
  { baseUrl := "https://api.openai.com/v1", apiKey := some apiKey, model }

/-- A local OpenAI-compatible server: llama-server (`llama-server -m … --jinja`,
port 8080) for Liquid's LFM models, or Ollama (port 11434). -/
def localServer (model : String) (baseUrl : String := "http://localhost:8080/v1") : ProviderConfig :=
  { baseUrl, model }

end OpenAI

/-! ## Anthropic -/

namespace Anthropic

def toolChoice : ToolChoice → Json
  | .auto => Json.mkObj [("type", "auto")]
  | .required => Json.mkObj [("type", "any")]
  | .none => Json.mkObj [("type", "none")]

/-- A tool's input must be an object. -/
def asObject (j : Json) : Json :=
  match j with
  | .obj _ => j
  | j => Json.mkObj [("input", j)]

/-- A message's role and content blocks. Tool results are user content. -/
def blocks : Message → Option (String × List Json)
  | .system _ => none
  | .user t => some ("user", if t.isEmpty then [] else [Json.mkObj [("type", "text"), ("text", .str t)]])
  | .assistant t calls => some ("assistant",
      (if t.isEmpty then [] else [Json.mkObj [("type", "text"), ("text", .str t)]]) ++
      calls.map fun c => Json.mkObj [("type", "tool_use"), ("id", .str c.id), ("name", .str c.name),
        ("input", asObject c.arguments)])
  | .tool id _ result isError => some ("user", [J.obj [("type", "tool_result"), ("tool_use_id", .str id),
      ("content", .str result), ("is_error", if isError then true else Json.null)]])

/-- Messages alternate between user and assistant: consecutive blocks of one
role go in one message. -/
def messages (ms : List Message) : List Json :=
  let grouped := (ms.filterMap blocks).foldl (init := ([] : List (String × List Json))) fun acc (role, bs) =>
    match acc.reverse with
    | (r, prev) :: rest => if r == role then (rest.reverse ++ [(r, prev ++ bs)]) else acc ++ [(role, bs)]
    | [] => [(role, bs)]
  (grouped.filter (!·.2.isEmpty)).map fun (role, bs) =>
    Json.mkObj [("role", .str role), ("content", Json.arr bs.toArray)]

def system (ms : List Message) : String :=
  "\n\n".intercalate (ms.filterMap fun | .system t => some t | _ => none)

def body (cfg : ProviderConfig) (req : LLM.Request) (stream : Bool) : Json :=
  let sys := system req.messages
  J.obj [
    ("model", .str cfg.model),
    ("max_tokens", toJson (req.maxTokens.getD cfg.maxTokens)),
    ("system", if sys.isEmpty then Json.null else .str sys),
    ("messages", Json.arr (messages req.messages).toArray),
    ("tools", if req.tools.isEmpty then Json.null else Json.arr (req.tools.map fun t =>
      Json.mkObj [("name", .str t.name), ("description", .str t.description),
        ("input_schema", t.inputSchema)]).toArray),
    ("tool_choice", if req.tools.isEmpty then Json.null else toolChoice req.toolChoice),
    ("temperature", J.opt req.temperature),
    ("stream", if stream then true else Json.null)]

def request (cfg : ProviderConfig) (req : LLM.Request) (stream : Bool) : Http.Request :=
  { method := "POST", url := cfg.baseUrl ++ "/messages",
    headers := [("Content-Type", "application/json"), ("anthropic-version", "2023-06-01")] ++
      (cfg.apiKey.map fun k => ("x-api-key", k)).toList ++ cfg.headers,
    body := (body cfg req stream).compress }

def usage (j : Json) : Usage :=
  { inputTokens := J.nat j "input_tokens", outputTokens := J.nat j "output_tokens" }

def parse (body : String) : Except String LLM.Completion := do
  let j ← Json.parse body
  let content := J.arr j "content"
  let text := String.join (content.filterMap fun b => if J.str b "type" == "text" then some (J.str b "text") else none)
  let calls := content.filterMap fun b =>
    if J.str b "type" == "tool_use" then
      some { id := J.str b "id", name := J.str b "name", arguments := J.get b "input" }
    else none
  if content.isEmpty && J.get j "error" != Json.null then throw (J.get j "error").compress
  pure { text, calls, stopReason := J.str j "stop_reason", usage := usage (J.get j "usage") }

/-- One streamed event: content blocks start, grow by deltas (text, or
pieces of a tool call's input JSON) and stop; `message_stop` ends it. -/
def feed (acc : StreamAcc) (ev : Sse.Event) : StreamAcc × String :=
  match Json.parse ev.data with
  | .error e => ({ acc with error := some s!"bad event: {e}" }, "")
  | .ok j =>
    let i := J.nat j "index"
    match J.str j "type" with
    | "message_start" =>
      ({ acc with usage := { acc.usage with inputTokens := J.nat (J.get (J.get j "message") "usage") "input_tokens" } }, "")
    | "content_block_start" =>
      let b := J.get j "content_block"
      if J.str b "type" == "tool_use" then
        (acc.updateCall i fun p => { p with id := J.str b "id", name := J.str b "name" }, "")
      else
        let t := J.str b "text"
        ({ acc with text := acc.text ++ t }, t)
    | "content_block_delta" =>
      let d := J.get j "delta"
      match J.str d "type" with
      | "text_delta" => let t := J.str d "text"; ({ acc with text := acc.text ++ t }, t)
      | "input_json_delta" => (acc.updateCall i fun p => { p with args := p.args ++ J.str d "partial_json" }, "")
      | _ => (acc, "")
    | "message_delta" =>
      ({ acc with stop := J.str (J.get j "delta") "stop_reason",
                  usage := { acc.usage with outputTokens := J.nat (J.get j "usage") "output_tokens" } }, "")
    | "message_stop" => ({ acc with done := true }, "")
    | "error" => ({ acc with error := some (J.get j "error").compress }, "")
    | _ => (acc, "")

def provider : Provider := { name := "anthropic", request, parse, feed }

def config (apiKey model : String) : ProviderConfig :=
  { baseUrl := "https://api.anthropic.com/v1", apiKey := some apiKey, model }

end Anthropic

/-! ## Gemini -/

namespace Gemini

def mode : ToolChoice → String
  | .auto => "AUTO"
  | .required => "ANY"
  | .none => "NONE"

/-- A function call part. Gemini's thought signature, and the call's id if
Gemini gave one, are sent back as they came. -/
def callPart (c : ToolCall) : Json :=
  let id := J.get c.extra "id"
  J.obj [("functionCall", J.obj [("name", .str c.name), ("args", Anthropic.asObject c.arguments), ("id", id)]),
         ("thoughtSignature", J.get c.extra "thoughtSignature")]

/-- A tool result: JSON results as themselves, text as a string. -/
def responsePart (calls : List ToolCall) (id name result : String) (isError : Bool) : Json :=
  let value : Json := (Json.parse result).toOption.getD (.str result)
  let callId := ((calls.find? (·.id == id)).map fun c => J.get c.extra "id").getD Json.null
  Json.mkObj [("functionResponse", J.obj [("name", .str name), ("id", callId),
    ("response", Json.mkObj [(if isError then "error" else "result", value)])])]

def contents (ms : List Message) : List Json :=
  let calls := ms.flatMap fun | .assistant _ cs => cs | _ => []
  let parts : List (String × List Json) := ms.filterMap fun
    | .system _ => none
    | .user t => some ("user", [Json.mkObj [("text", .str t)]])
    | .assistant t cs => some ("model",
        (if t.isEmpty then [] else [Json.mkObj [("text", .str t)]]) ++ cs.map callPart)
    | .tool id name result isError => some ("user", [responsePart calls id name result isError])
  let grouped := parts.foldl (init := ([] : List (String × List Json))) fun acc (role, ps) =>
    match acc.reverse with
    | (r, prev) :: rest => if r == role then (rest.reverse ++ [(r, prev ++ ps)]) else acc ++ [(role, ps)]
    | [] => [(role, ps)]
  (grouped.filter (!·.2.isEmpty)).map fun (role, ps) =>
    Json.mkObj [("role", .str role), ("parts", Json.arr ps.toArray)]

def body (_cfg : ProviderConfig) (req : LLM.Request) : Json :=
  let sys := Anthropic.system req.messages
  J.obj [
    ("systemInstruction", if sys.isEmpty then Json.null else
      Json.mkObj [("parts", Json.arr #[Json.mkObj [("text", .str sys)]])]),
    ("contents", Json.arr (contents req.messages).toArray),
    ("tools", if req.tools.isEmpty then Json.null else Json.arr #[Json.mkObj [("functionDeclarations",
      Json.arr (req.tools.map fun t => Json.mkObj [("name", .str t.name),
        ("description", .str t.description), ("parametersJsonSchema", t.inputSchema)]).toArray)]]),
    ("toolConfig", if req.tools.isEmpty then Json.null else
      Json.mkObj [("functionCallingConfig", Json.mkObj [("mode", .str (mode req.toolChoice))])]),
    ("generationConfig", J.obj [("temperature", J.opt req.temperature),
      ("maxOutputTokens", J.opt req.maxTokens)])]

def request (cfg : ProviderConfig) (req : LLM.Request) (stream : Bool) : Http.Request :=
  { method := "POST",
    url := cfg.baseUrl ++ s!"/models/{cfg.model}:" ++
      (if stream then "streamGenerateContent?alt=sse" else "generateContent"),
    headers := [("Content-Type", "application/json")] ++
      (cfg.apiKey.map fun k => ("x-goog-api-key", k)).toList ++ cfg.headers,
    body := (body cfg req).compress }

def usage (j : Json) : Usage :=
  { inputTokens := J.nat j "promptTokenCount", outputTokens := J.nat j "candidatesTokenCount" }

/-- The text and calls in one response or one streamed chunk. Thoughts are
skipped. Calls are numbered from `first`, for ids when Gemini gives none. -/
def partsOf (j : Json) (first : Nat) : String × List ToolCall :=
  let parts := match (J.arr j "candidates").head? with
    | some c => J.arr (J.get c "content") "parts"
    | none => []
  let text := String.join (parts.filterMap fun p =>
    if J.get p "thought" == true then none
    else if J.get p "text" == Json.null then none else some (J.str p "text"))
  let calls := (parts.filter fun p => J.get p "functionCall" != Json.null).zipIdx.map fun (p, i) =>
    let f := J.get p "functionCall"
    { id := if (J.str f "id").isEmpty then s!"call_{first + i}" else J.str f "id",
      name := J.str f "name", arguments := J.get f "args",
      extra := J.obj [("thoughtSignature", J.get p "thoughtSignature"), ("id", J.get f "id")] : ToolCall }
  (text, calls)

def finishReason (j : Json) : String :=
  match (J.arr j "candidates").head? with
  | some c => J.str c "finishReason"
  | none => ""

def parse (body : String) : Except String LLM.Completion := do
  let j ← Json.parse body
  if J.arr j "candidates" |>.isEmpty then throw s!"no candidates in: {body.take 300}"
  let (text, calls) := partsOf j 0
  pure { text, calls, stopReason := finishReason j, usage := usage (J.get j "usageMetadata") }

/-- Each streamed event is a partial response: new text, and whole calls. -/
def feed (acc : StreamAcc) (ev : Sse.Event) : StreamAcc × String :=
  match Json.parse ev.data with
  | .error e => ({ acc with error := some s!"bad event: {e}" }, "")
  | .ok j =>
    if J.get j "error" != Json.null then ({ acc with error := some (J.get j "error").compress }, "") else
    let (text, calls) := partsOf j acc.calls.length
    let acc := calls.foldl (init := acc) fun acc c =>
      { acc with calls := acc.calls ++ [(acc.calls.length,
          { id := c.id, name := c.name, args := c.arguments.compress, extra := c.extra })] }
    let acc := { acc with text := acc.text ++ text,
                          stop := if (finishReason j).isEmpty then acc.stop else finishReason j,
                          usage := if J.get j "usageMetadata" != Json.null then usage (J.get j "usageMetadata") else acc.usage }
    (acc, text)

def provider : Provider := { name := "gemini", request, parse, feed }

def config (apiKey model : String) : ProviderConfig :=
  { baseUrl := "https://generativelanguage.googleapis.com/v1beta", apiKey := some apiKey, model }

end Gemini

end EleAi
