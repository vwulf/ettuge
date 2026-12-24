import EleAi.Providers
import EleAi.McpClient
import EleAi.Meter

/-!
# Tests

Everything is handled purely: the model is `LLM.replay` (fixed answers, every
request recorded), HTTP is `Http.runWith`, and MCP servers are Ele's own
server reached by `McpRpc.loopback`. No network and no keys, so CI runs all
of it.
-/

namespace EleAi.Tests

open Lean Ele EleAi

instance {ε α : Type} [BEq ε] [BEq α] : BEq (Except ε α) where
  beq
    | .ok a, .ok b => a == b
    | .error a, .error b => a == b
    | _, _ => false

/-! ## Schemas -/

/-- A search leaf's answer. -/
structure Finding where
  /-- Whether this text contains the answer. -/
  found  : Bool
  answer : String
  note   : Option String := none
  deriving ToJson, FromJson, BEq, Repr, JsonSchema

/-- What kind of work a request asks for. -/
inductive TaskKind where
  /-- Find one fact. -/
  | search
  /-- Condense the whole text. -/
  | summarize
  deriving ToJson, FromJson, BEq, Repr

deriving instance JsonSchema for TaskKind

#guard (JsonSchema.of Finding).compress ==
  "{\"additionalProperties\":false,\"properties\":{\"answer\":{\"type\":\"string\"},\"found\":{\"description\":\"Whether this text contains the answer.\",\"type\":\"boolean\"},\"note\":{\"type\":\"string\"}},\"required\":[\"found\",\"answer\"],\"type\":\"object\"}"
#guard (JsonSchema.of TaskKind).compress ==
  "{\"description\":\"What kind of work a request asks for. `search`: Find one fact.; `summarize`: Condense the whole text.\",\"enum\":[\"search\",\"summarize\"],\"type\":\"string\"}"
#guard (JsonSchema.of (List Nat)).compress == "{\"items\":{\"minimum\":0,\"type\":\"integer\"},\"type\":\"array\"}"

/-! ## Typed answers and tools, with a replayed model -/

abbrev Row := [LLM, Conversation, Abort AiError]

structure AddArgs where
  a : Int
  b : Int
  deriving FromJson, JsonSchema

def add : Tool Row := Tool.make "add" "Add two integers." fun (x : AddArgs) => pure (x.a + x.b)

/-- A replayed model's answer: some text and calls. -/
def reply (text : String := "") (calls : List (String × Json) := []) : LLM.Completion :=
  { text, calls := calls.zipIdx.map fun ((n, args), i) => { id := s!"c{i}", name := n, arguments := args } }

def runRow {α : Type} (replies : List LLM.Completion) (x : Pending Row α) :
    Except AiError (List LLM.Request × α) :=
  x |> LLM.replay replies |> AI.run |> Abort.run AiError |> Pending.run

def sum : Pending Row Int := AI.genFor Int "What is 2 + 3? Use the tool." [add]

-- The model calls `add`, then gives its answer through `result`.
def sumRun := runRow [reply (calls := [("add", json% {"a": 2, "b": 3})]),
                      reply (calls := [("result", json% {"result": 5})])] sum

#guard match sumRun with | .ok (reqs, 5) => reqs.length == 2 | _ => false
-- The second request carries the tool's result, and offers `add` and `result`.
#guard match sumRun with
  | .ok (reqs, _) => match reqs[1]? with
    | some r => r.messages.contains (.tool "c0" "add" "5") &&
        r.tools.map (·.name) == ["add", "result"] && r.toolChoice == .required
    | none => false
  | _ => false

-- Arguments that do not decode go back to the model as a tool error.
#guard match runRow [reply (calls := [("add", json% {"a": "two"})]),
                     reply (calls := [("result", json% {"result": 0})])] sum with
  | .ok ([_, r], 0) => r.messages.any fun | .tool _ "add" _ true => true | _ => false
  | _ => false

-- A typed structure; a wrong-shaped result is reported, and the next is taken.
def find : Pending Row Finding := AI.genFor Finding "Is 7319-ALPHA in this log?"
#guard runRow [reply (calls := [("result", json% {"result": {"found": "yes"}})]),
               reply (calls := [("result", json% {"result": {"found": true, "answer": "7319-ALPHA"}})])] find
  matches .ok (_, { found := true, answer := "7319-ALPHA", note := none })

-- A model that answers in plain JSON text instead of calling the tool.
#guard runRow [reply "{\"found\": false, \"answer\": \"\"}"] find matches .ok (_, { found := false, .. })

-- An enumeration.
#guard runRow [reply (calls := [("result", json% {"result": "summarize"})])]
  (AI.genFor TaskKind "Summarize these interviews.") matches .ok (_, .summarize)

-- Out of iterations: a typed failure, not a hang.
#guard runRow (List.replicate 3 (reply "no idea"))
  (AI.gen Int (opts := { maxIterations := 3 })) matches .error (.noResult 3 _)

-- `chat` runs tools until the model answers in text.
#guard runRow [reply (calls := [("add", json% {"a": 40, "b": 2})]), reply "It is 42."]
  (AI.ask "What is 40 + 2?" [add]) matches .ok ([_, _], "It is 42.")

-- `fresh` runs on an empty conversation and restores the current one.
def freshCheck : Pending Row (Nat × Nat) := do
  AI.user "one"; AI.user "two"
  let inner ← AI.fresh do AI.user "x"; pure (← AI.context).length
  pure (inner, (← AI.context).length)
#guard runRow [] freshCheck matches .ok (_, (1, 2))

/-! ## Providers -/

def req : LLM.Request :=
  { messages := [.system "Be brief.", .user "Add 2 and 3.",
                 .assistant "" [{ id := "c0", name := "add", arguments := (json% {"a": 2, "b": 3}) }],
                 .tool "c0" "add" "5"],
    tools := [add.spec], toolChoice := .required }

def field (body : String) (path : List String) : Json :=
  match Json.parse body with
  | .ok j => path.foldl (fun j k => match k.toNat? with
      | some i => (j.getArrVal? i).toOption.getD Json.null
      | none => j.getObjValD k) j
  | .error _ => Json.null

-- OpenAI-compatible: messages in order, tool calls with string arguments.
def oaBody := (OpenAI.request (OpenAI.localServer "lfm2") req false).body
#guard field oaBody ["messages", "2", "tool_calls", "0", "function", "arguments"] == "{\"a\":2,\"b\":3}"
#guard field oaBody ["messages", "3", "tool_call_id"] == "c0"
#guard field oaBody ["tool_choice"] == "required"
#guard field oaBody ["tools", "0", "function", "parameters", "required"] == json% ["a", "b"]
#guard (OpenAI.request (OpenAI.config "k" "gpt") req false).headers.lookup "Authorization" == some "Bearer k"

-- Anthropic: system apart; the tool result is user content after the call.
def anBody := (Anthropic.request (Anthropic.config "k" "claude") req false).body
#guard field anBody ["system"] == "Be brief."
#guard field anBody ["messages", "1", "content", "0", "type"] == "tool_use"
#guard field anBody ["messages", "2", "content", "0", "tool_use_id"] == "c0"
#guard field anBody ["tool_choice", "type"] == "any"
#guard field anBody ["max_tokens"] == (4096 : Nat)

-- Gemini: calls and responses as parts; the thought signature goes back.
def gmCall : ToolCall :=
  { id := "call_0", name := "add", arguments := json% {"a": 2, "b": 3},
    extra := json% {"thoughtSignature": "sig"} }
def gmReq : LLM.Request :=
  { req with messages := [.user "Add.", .assistant "" [gmCall], .tool "call_0" "add" "5"] }
def gmBody := (Gemini.request (Gemini.config "k" "gemini") gmReq false).body
#guard field gmBody ["contents", "1", "role"] == "model"
#guard field gmBody ["contents", "1", "parts", "0", "thoughtSignature"] == "sig"
#guard field gmBody ["contents", "2", "parts", "0", "functionResponse", "response", "result"] == (5 : Nat)
#guard field gmBody ["toolConfig", "functionCallingConfig", "mode"] == "ANY"
#guard (Gemini.request (Gemini.config "k" "gemini") req true).url.endsWith ":streamGenerateContent?alt=sse"

-- Reading whole responses.
def addCall (id : String) : ToolCall := { id, name := "add", arguments := (json% {"a": 2, "b": 3}) }

#guard OpenAI.parse "{\"choices\":[{\"message\":{\"content\":null,\"tool_calls\":[{\"id\":\"c0\",\"type\":\"function\",\"function\":{\"name\":\"add\",\"arguments\":\"{\\\"a\\\":2,\\\"b\\\":3}\"}}]},\"finish_reason\":\"tool_calls\"}],\"usage\":{\"prompt_tokens\":10,\"completion_tokens\":5}}"
  == .ok { calls := [addCall "c0"], stopReason := "tool_calls", usage := { inputTokens := 10, outputTokens := 5 } }
#guard Anthropic.parse "{\"content\":[{\"type\":\"text\",\"text\":\"Adding.\"},{\"type\":\"tool_use\",\"id\":\"t1\",\"name\":\"add\",\"input\":{\"a\":2,\"b\":3}}],\"stop_reason\":\"tool_use\",\"usage\":{\"input_tokens\":7,\"output_tokens\":3}}"
  == .ok { text := "Adding.", calls := [addCall "t1"], stopReason := "tool_use", usage := { inputTokens := 7, outputTokens := 3 } }
#guard (Gemini.parse "{\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"hmm\",\"thought\":true},{\"text\":\"Adding.\"},{\"functionCall\":{\"name\":\"add\",\"args\":{\"a\":2,\"b\":3}},\"thoughtSignature\":\"sig\"}]},\"finishReason\":\"STOP\"}]}").map (fun c => (c.text, c.calls.map (·.name), c.calls.map (·.extra)))
  == .ok ("Adding.", ["add"], [json% {"thoughtSignature": "sig"}])

-- Streams: put together from events, they give the same completion.
def feedAll (p : Provider) (stream : String) : Except String LLM.Completion × List String :=
  let (acc, deltas) := (Sse.parse stream).foldl (init := (({} : StreamAcc), ([] : List String)))
    fun (acc, ds) ev => let (acc', d) := p.feed acc ev; (acc', if d.isEmpty then ds else ds ++ [d])
  (acc.finish, deltas)

def oaStream := "data: {\"choices\":[{\"delta\":{\"content\":\"Add\"}}]}

data: {\"choices\":[{\"delta\":{\"content\":\"ing.\",\"tool_calls\":[{\"index\":0,\"id\":\"c0\",\"function\":{\"name\":\"add\",\"arguments\":\"{\\\"a\\\":\"}}]}}]}

data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"function\":{\"arguments\":\"2,\\\"b\\\":3}\"}}]},\"finish_reason\":\"tool_calls\"}]}

data: [DONE]

"
#guard feedAll OpenAI.provider oaStream ==
  (.ok { text := "Adding.", calls := [addCall "c0"], stopReason := "tool_calls" }, ["Add", "ing."])

def anStream := "event: message_start
data: {\"type\":\"message_start\",\"message\":{\"usage\":{\"input_tokens\":7}}}

event: content_block_delta
data: {\"type\":\"content_block_delta\",\"index\":0,\"delta\":{\"type\":\"text_delta\",\"text\":\"Adding.\"}}

event: content_block_start
data: {\"type\":\"content_block_start\",\"index\":1,\"content_block\":{\"type\":\"tool_use\",\"id\":\"t1\",\"name\":\"add\",\"input\":{}}}

event: content_block_delta
data: {\"type\":\"content_block_delta\",\"index\":1,\"delta\":{\"type\":\"input_json_delta\",\"partial_json\":\"{\\\"a\\\": 2, \\\"b\\\": 3}\"}}

event: message_delta
data: {\"type\":\"message_delta\",\"delta\":{\"stop_reason\":\"tool_use\"},\"usage\":{\"output_tokens\":3}}

event: message_stop
data: {\"type\":\"message_stop\"}

"
#guard feedAll Anthropic.provider anStream ==
  (.ok { text := "Adding.", calls := [addCall "t1"], stopReason := "tool_use",
         usage := { inputTokens := 7, outputTokens := 3 } }, ["Adding."])

/-! ## A provider handler end to end, with HTTP faked -/

abbrev ProvRow := [Async, Conversation, Abort AiError, Clock, Random, Log, Console]

/-- Run a program whose `LLM` goes through `p`, answering HTTP with
`fake`, and printing streamed text: under the virtual clock (from 0), with
seeded randomness, collecting the log. Gives the printed text, the log, the
final virtual time and the result. -/
def viaFakeLog {α : Type} (p : Provider) (cfg : ProviderConfig)
    (fake : Http.Request → Except HttpError Http.Response) (x : Pending (LLM :: ProvRow) α) :
    List String × List Log.Entry × Nat × Except AiError (Option α) :=
  let (printed, logs, t, r) := x |> LLM.via p cfg (fun d => Console.println d) |> Http.runWith fake
    |> Async.run 100000 |> AI.run |> Abort.run AiError |> Clock.runTest 0 |> Random.runSeeded 1
    |> Log.run |> Console.run |> Pending.run
  (printed, logs, t, r)

/-- `viaFakeLog`, keeping only the printed text and the result. -/
def viaFake {α : Type} (p : Provider) (cfg : ProviderConfig) (fake : Http.Request → Except HttpError Http.Response)
    (x : Pending (LLM :: ProvRow) α) : List String × Except AiError (Option α) :=
  let (printed, _, _, r) := viaFakeLog p cfg fake x
  (printed, r)

def okBody (text : String) : Http.Response :=
  { status := 200, body := s!"\{\"choices\":[\{\"message\":\{\"content\":\"{text}\"},\"finish_reason\":\"stop\"}]}" }

#guard viaFake OpenAI.provider (OpenAI.localServer "lfm2") (fun _ => .ok (okBody "hi")) (AI.ask "hello")
  matches ([], .ok (some "hi"))

-- Streaming: the text reaches `onDelta` piece by piece.
def oaTextStream := "data: {\"choices\":[{\"delta\":{\"content\":\"Hel\"}}]}

data: {\"choices\":[{\"delta\":{\"content\":\"lo.\"},\"finish_reason\":\"stop\"}]}

data: [DONE]

"
#guard viaFake OpenAI.provider { OpenAI.localServer "lfm2" with stream := true }
  (fun r => if r.body.contains "\"stream\":true" then .ok { status := 200, body := oaTextStream } else .ok (okBody "?"))
  (AI.ask "hello") matches (["Hel", "lo."], .ok (some "Hello."))

-- A 429 is retried; a 400 is not.
#guard viaFake OpenAI.provider { OpenAI.localServer "lfm2" with retries := 2 }
  (fun _ => .ok { status := 429, body := "slow down" }) (AI.ask "hello")
  matches ([], .error (.http (.status 429 _ _)))
#guard viaFake Anthropic.provider (Anthropic.config "k" "claude")
  (fun _ => .ok { status := 400, body := "{\"error\":{\"message\":\"bad\"}}" }) (AI.ask "hello")
  matches ([], .error (.http (.status 400 _ _)))

-- Retries wait as the schedule says, on the virtual clock, and honour a
-- server's `Retry-After` when it asks for longer. Each retry is logged with
-- its wait; the completion is logged with its latency and tokens.
/-- A server that always answers 429, asking to wait `afterSecs`. -/
def alwaysLimited (afterSecs : Nat) : Http.Request → Except HttpError Http.Response :=
  fun _ => .ok { status := 429, body := "slow down", headers := [("retry-after", toString afterSecs)] }

def retryLog := viaFakeLog OpenAI.provider
  { OpenAI.localServer "lfm2" with retries := 3, backoffMs := 1000, jitterPct := 0 }
  (alwaysLimited 5) (AI.ask "hello")

-- Three retries, each waiting the server's 5 s, which is longer than each
-- of the backoff's 1, 2 and 4 s, so 15 s of virtual time pass.
#guard retryLog.2.2.1 == 15000
#guard (retryLog.2.1.filter (·.message == "llm.retry")).map (·.fields.lookup "wait_ms") ==
  [some (Lean.toJson 5000), some (Lean.toJson 5000), some (Lean.toJson 5000)]
#guard (retryLog.2.1.filter (·.message == "llm.failed")).length == 1
#guard retryLog.2.2.2 matches .error (.http (.status 429 _ _))

-- Without `Retry-After`, the waits follow the exponential backoff, capped.
def backoffLog := viaFakeLog OpenAI.provider
  { OpenAI.localServer "lfm2" with retries := 4, backoffMs := 1000, maxBackoffMs := 3000, jitterPct := 0 }
  (fun _ => .ok { status := 503, body := "busy" }) (AI.ask "hello")
#guard (backoffLog.2.1.filter (·.message == "llm.retry")).map (·.fields.lookup "wait_ms") ==
  [some (Lean.toJson 1000), some (Lean.toJson 2000), some (Lean.toJson 3000), some (Lean.toJson 3000)]
#guard backoffLog.2.2.1 == 9000

-- A success is logged once, with its provider, model and latency.
#guard (viaFakeLog OpenAI.provider (OpenAI.localServer "lfm2") (fun _ => .ok (okBody "hi"))
  (AI.ask "hello")).2.1.map (·.message) == ["llm.complete"]

/-! ## Fault injection

`Http.faulty` fails a share of requests between the provider handler and the
(faked) network, drawing from the seeded `Random`, so each seed is one exact,
replayable run. `Faults.sweep` runs the check over many seeds. -/

def viaFaults {α : Type} (f : Faults) (seed : Nat) (p : Provider) (cfg : ProviderConfig)
    (fake : Http.Request → Except HttpError Http.Response) (x : Pending (LLM :: ProvRow) α) :
    List String × List Log.Entry × Except AiError (Option α) :=
  let (printed, logs, _, r) := x |> LLM.via p cfg (fun d => Console.println d) |> Http.faulty f
    |> Http.runWith fake |> Async.run 100000 |> AI.run |> Abort.run AiError |> Clock.runTest 0
    |> Random.runSeeded seed.toUInt64 |> Log.run |> Console.run |> Pending.run
  (printed, logs, r)

def askUnder (f : Faults) (retries : Nat) (seed : Nat) : List Log.Entry × Except AiError (Option String) :=
  (viaFaults f seed OpenAI.provider { OpenAI.localServer "lfm2" with retries }
    (fun _ => .ok (okBody "hi")) (AI.ask "hello")).2

def retriesIn (logs : List Log.Entry) : Nat := (logs.filter (·.message == "llm.retry")).length

-- With 30% of requests failing (503s) and five retries, every one of 50
-- seeded runs still answers, after 18 retries in all.
#guard Faults.sweep (List.range 50) (fun s => (askUnder { failPct := 30 } 5 s).2 matches .ok (some "hi")) == []
#guard ((List.range 50).map fun s => retriesIn (askUnder { failPct := 30 } 5 s).1).foldl (· + ·) 0 == 18
-- Without retries, about 30% of the runs fail (15 of 50).
#guard (Faults.sweep (List.range 50) fun s => (askUnder { failPct := 30 } 0 s).2 matches .ok (some "hi")).length == 15
-- Transport errors (no connection) are retried too.
#guard Faults.sweep (List.range 50)
  (fun s => (askUnder { failPct := 30, transportPct := 100 } 5 s).2 matches .ok (some "hi")) == []
-- When every request fails, the failure surfaces once retries run out.
#guard (askUnder { failPct := 100 } 2 0).2 matches .error (.http (.status 503 _ _))
#guard retriesIn (askUnder { failPct := 100 } 2 0).1 == 2

/-! ### Streams that are cut

A stream cut before any of its text went to `onDelta` is retried; one cut
after that is an error, since a second attempt would show the answer from its
start again. The stream here says who speaks before it says anything, as
OpenAI's do, so there are reads to cut on both sides of the first text. -/

def streamUnder (f : Faults) (retries seed : Nat) : List String × List Log.Entry × Except AiError (Option String) :=
  viaFaults f seed OpenAI.provider { OpenAI.localServer "lfm2" with stream := true, retries }
    (fun _ => .ok { status := 200, body := "data: {\"choices\":[{\"delta\":{\"role\":\"assistant\"}}]}\n\n" ++ oaTextStream })
    (AI.ask "hello")

-- When every read is cut, no text is ever shown, and the cut surfaces once
-- the retries run out: an error, not a hang.
#guard streamUnder { cutPct := 100 } 2 0 matches ([], _, .error (.http (.transport _)))
#guard retriesIn (streamUnder { cutPct := 100 } 2 0).2.1 == 2

-- With one read in ten cut, over 200 seeds: what was shown is the answer or
-- the start of it, never a part of it twice, and only the whole of it counts
-- as an answer.
#guard Faults.sweep (List.range 200) (fun s => match streamUnder { cutPct := 10 } 5 s with
  | (["Hel", "lo."], _, .ok (some "Hello.")) => true
  | (shown, _, .error (.http (.transport _))) => shown.isPrefixOf ["Hel", "lo."] && !shown.isEmpty
  | _ => false) == []

/-- How 200 seeded runs end with `retries` retries: with the answer, cut
before any text, or cut after some. -/
def streamEnds (retries : Nat) : Nat × Nat × Nat :=
  (List.range 200).foldl (init := (0, 0, 0)) fun (ok, before, after) s =>
    match streamUnder { cutPct := 10 } retries s with
    | (_, _, .ok _) => (ok + 1, before, after)
    | ([], _, .error _) => (ok, before + 1, after)
    | (_, _, .error _) => (ok, before, after + 1)

-- Without retries, 69 of the 200 are cut before any text. With five, none
-- end there: only a cut after some text is left as an error.
#guard streamEnds 0 == (82, 69, 49)
#guard streamEnds 5 == (131, 0, 69)

/-! ## The MCP server -/

abbrev SRow := [Abort AiError]
def tools : List (Tool SRow) :=
  [Tool.make "add" "Add two integers." fun (x : AddArgs) => pure (x.a + x.b),
   Tool.make? "half" "Halve an even number." fun (n : Nat) =>
     pure (if n % 2 == 0 then .ok (n / 2) else .error s!"{n} is odd")]

def serve (msg : Json) : Option Json :=
  match (Mcp.Server.handle { name := "test" } tools msg |> Abort.run AiError |> Pending.run) with
  | .ok r => r
  | .error _ => none

def modernMeta : Json := Mcp.requestMeta "2026-07-28" {}

#guard (serve (json% {"jsonrpc": "2.0", "id": 1, "method": "initialize",
    "params": {"protocolVersion": "2025-06-18"}})).map (·.getObjValD "result" |>.getObjValD "protocolVersion")
  == some "2025-06-18"
#guard (serve (json% {"jsonrpc": "2.0", "method": "notifications/initialized"})) == none
#guard (serve (Mcp.Rpc.request 2 "server/discover" (Json.mkObj [("_meta", modernMeta)]))).map
  (·.getObjValD "result" |>.getObjValD "resultType") == some "complete"
#guard (serve (Mcp.Rpc.request 3 "tools/list" (Json.mkObj []))).map
  (fun r => ((r.getObjValD "result").getObjValD "tools").getArr?.toOption.map (·.size)) == some (some 2)
-- A modern call: structured content where the result is an object; text here.
#guard (serve (Mcp.Rpc.request 4 "tools/call" (Json.mkObj [("name", "add"),
    ("arguments", json% {"a": 2, "b": 3}), ("_meta", modernMeta)]))).map
  (fun r => ((r.getObjValD "result").getObjValD "content").getArrVal? 0 |>.toOption.map (·.getObjValD "text"))
  == some (some (Json.str "5"))
-- A tool's own failure is a result with `isError`, not a protocol error.
#guard (serve (Mcp.Rpc.request 5 "tools/call" (Json.mkObj [("name", "half"), ("arguments", json% {"input": 3})]))).map
  (·.getObjValD "result" |>.getObjValD "isError") == some true
#guard (serve (Mcp.Rpc.request 6 "tools/call" (Json.mkObj [("name", "nope")]))).map
  (·.getObjValD "error" |>.getObjValD "code") == some (-32602 : Int)
#guard (serve (Mcp.Rpc.request 7 "tools/list" (Json.mkObj [("_meta", Mcp.requestMeta "1900-01-01" {})]))).map
  (·.getObjValD "error" |>.getObjValD "code") == some (-32022 : Int)
#guard (serve (Mcp.Rpc.request 8 "resources/list" (Json.mkObj []))).map
  (·.getObjValD "error" |>.getObjValD "code") == some (-32601 : Int)

/-! ## The MCP client, against Ele's own server -/

abbrev CRow := [McpRpc, LLM, Conversation, Abort AiError]

/-- A legacy-only server: no `server/discover`, so the client falls back. -/
def legacyServe (msg : Json) : Option Json :=
  if J.str msg "method" == "server/discover" then
    some (Mcp.Rpc.error (J.get msg "id") Mcp.Rpc.methodNotFound "Method not found")
  else serve msg

def withServers {α : Type} (replies : List LLM.Completion) (x : Pending CRow α) :
    Except AiError (List LLM.Request × α) :=
  x |> McpRpc.loopback (fun name msg => pure (if name == "legacy" then legacyServe msg else serve msg))
    |> LLM.replay replies |> AI.run |> Abort.run AiError |> Pending.run

def eraOf (server : String) : Pending CRow String := do
  match ← Mcp.connect server with
  | .ok s => pure (reprStr s.era)
  | .error e => pure (toString e)

#guard withServers [] (eraOf "modern") matches .ok (_, "EleAi.Mcp.Era.modern \"2026-07-28\"")
#guard withServers [] (eraOf "legacy") matches .ok (_, "EleAi.Mcp.Era.legacy \"2025-11-25\"")

/-- An agent whose tools come from an MCP server. -/
def agent (server : String) : Pending CRow Int := do
  let .ok s ← Mcp.connect server | Abort.fail (AiError.tool "mcp" "connect failed")
  let .ok ts ← Mcp.tools s | Abort.fail (AiError.tool "mcp" "tools/list failed")
  AI.genFor Int "What is 2 + 3?" ts

def agentReplies : List LLM.Completion :=
  [reply (calls := [("add", json% {"a": 2, "b": 3})]), reply (calls := [("result", json% {"result": 5})])]

#guard withServers agentReplies (agent "modern") matches .ok (_, 5)
#guard withServers agentReplies (agent "legacy") matches .ok (_, 5)
-- The model sees the remote tool's result.
#guard match withServers agentReplies (agent "modern") with
  | .ok ([_, r], _) => r.messages.contains (.tool "c0" "add" "5")
  | _ => false

/-! ## The MCP client over Streamable HTTP, with HTTP faked -/

def sseResponse (reply : Json) (extra : List (String × String)) : Http.Response :=
  let ev : Sse.Event := { data := reply.compress }
  { status := 200, body := Sse.render [ev], headers := [("content-type", "text/event-stream")] ++ extra }

/-- A fake HTTP MCP server: Ele's server behind a URL, answering as an event
stream, and giving a legacy session id on `initialize`. -/
def httpServer (legacy : Bool) (r : Http.Request) : Except HttpError Http.Response :=
  match Json.parse r.body with
  | .error _ => .ok { status := 400, body := "" }
  | .ok msg =>
    if legacy && J.str msg "method" == "server/discover" then .ok { status := 400, body := "bad request" }
    else if legacy && J.str msg "method" == "tools/list" && r.headers.lookup "Mcp-Session-Id" != some "s-1" then
      .ok { status := 400, body := "missing session" }
    else match serve msg with
      | none => .ok { status := 202, body := "" }
      | some reply => .ok (sseResponse reply
          (if J.str msg "method" == "initialize" then [("mcp-session-id", "s-1")] else []))

def overHttp (legacy : Bool) : Except AiError (Option (List String)) :=
  (do
    let .ok s ← Mcp.connect "remote" | pure []
    let .ok ts ← Mcp.listTools s | pure []
    pure (ts.map (·.name)) : Pending [McpRpc, Async, Abort AiError] (List String))
  |> McpRpc.viaHttp [("remote", { url := "https://mcp.example/mcp" })]
  |> Http.runWith (httpServer legacy) |> Async.run 1000 |> Abort.run AiError |> Pending.run

#guard overHttp false matches .ok (some ["add", "half"])
#guard overHttp true matches .ok (some ["add", "half"])

-- Header values that are not plain ASCII are sent in Base64.
#guard McpRpc.headerValue "get_weather" == "get_weather"
#guard McpRpc.headerValue "Hello, 世界" == "=?base64?SGVsbG8sIOS4lueVjA==?="

/-! ## Metering: budgets and circuit breakers -/

def hello : LLM.Request := { messages := [.user "hello"] }

/-- Four calls in a row, each answer as a value. -/
def fourCalls {es : List Sig} [Member LLM es] : Pending es (List (Except AiError LLM.Completion)) :=
  (List.range 4).mapM fun _ => LLM.attempt hello

-- Each call uses 15 tokens; with a budget of 40, the fourth is refused
-- without reaching the model.
#guard match fourCalls (es := [LLM, Var LLM.Spend]) |> LLM.budgeted 40
    |> LLM.record (fun _ => .ok { text := "hi", usage := { inputTokens := 10, outputTokens := 5 } })
    |> Var.run ({} : LLM.Spend) |> Pending.run with
  | (spend, reqs, rs) => reqs.length == 3 && spend.total == 45 &&
      (rs.getLast? matches some (.error (.budget 45 40)))

/-- Two failures open the circuit for a second: the third call is held back
without reaching the model; after the cooldown one call goes through. -/
def breakerRun : Pending [LLM, Clock, Var LLM.Breaker] (List (Except AiError LLM.Completion)) := do
  let a ← LLM.attempt hello
  let b ← LLM.attempt hello
  let c ← LLM.attempt hello
  Clock.sleep 1000
  let d ← LLM.attempt hello
  pure [a, b, c, d]

#guard match breakerRun |> LLM.breaker |> LLM.record (fun _ => .error (.badResponse "down"))
    |> Clock.runTest 0 |> Var.run ({ threshold := 2, cooldownMs := 1000 } : LLM.Breaker) |> Pending.run with
  | (b, _, reqs, [_, _, .error (.circuitOpen 1000), .error (.badResponse _)]) =>
    reqs.length == 3 && b.openUntil == 2000
  | _ => false

end EleAi.Tests
