import EleAi.Provider

/-!
# Cassettes: record model calls, replay them without a network

Evals, phase 1. A *cassette* is the list of a run's model calls: each call's
request key, a short preview of the request, the completion (or error), and
how long it took. `Cassette.tape` sits between a program and its `LLM`
handler and emits one `Cassette.Entry` per call, whichever handler answers.
Written to a file as JSON lines, a cassette recorded once against a live model
is replayed in CI with no key and no network: `Cassette.replay` answers each
call from the cassette.

## Keys, not order

Calls are matched by what they ask, not by when they were made. A λ-RLM run
makes its leaf calls in parallel fibers, so their order changes from run to
run; a key computed from the request's content (its messages, tools, tool
choice and sampling settings) finds the right answer whatever the order. The
same request made twice is answered by its recorded answers in turn.

## What a cassette keeps

The completion in full, and of the request only its key and a preview (how
many messages, the tools offered, and the start of the last user message).
That keeps cassettes small enough to commit, and keeps most of a prompt, which
may hold private text, out of the repository. A cassette cannot be replayed
against a different program: a changed prompt is a different key, and the
replay reports a miss.

## Checking bounds on traces

Every tape entry is a model call, so counting entries counts the calls a run
made, live or replayed. `ele-rlm` checks that count against λ-RLM's proved
bound and fails if it is broken.
-/

namespace EleAi

open Lean Ele

/-! ## JSON for requests and completions -/

namespace Cassette

def toolCallJson (c : ToolCall) : Json :=
  J.obj [("id", .str c.id), ("name", .str c.name), ("arguments", c.arguments), ("extra", c.extra)]

def messageJson : Message → Json
  | .system t => J.obj [("role", "system"), ("text", .str t)]
  | .user t => J.obj [("role", "user"), ("text", .str t)]
  | .assistant t calls => J.obj [("role", "assistant"), ("text", .str t),
      ("calls", .arr (calls.map toolCallJson).toArray)]
  | .tool id name result isError => J.obj [("role", "tool"), ("id", .str id), ("name", .str name),
      ("result", .str result), ("isError", toJson isError)]

def choiceName : ToolChoice → String
  | .auto => "auto" | .required => "required" | .none => "none"

/-- The request as JSON: everything a provider sends, so equal JSON means an
equal request. -/
def requestJson (r : LLM.Request) : Json :=
  J.obj [("messages", .arr (r.messages.map messageJson).toArray),
    ("tools", .arr (r.tools.map fun t => J.obj [("name", .str t.name),
      ("description", .str t.description), ("inputSchema", t.inputSchema)]).toArray),
    ("toolChoice", .str (choiceName r.toolChoice)),
    ("temperature", J.opt r.temperature), ("maxTokens", J.opt r.maxTokens)]

/-- A request's key: a hash of its JSON, in hex. -/
def keyOf (r : LLM.Request) : String :=
  let h := (requestJson r).compress.hash
  let hex := String.ofList (Nat.toDigits 16 h.toNat)
  String.ofList (List.replicate (16 - hex.length) '0') ++ hex

/-- What a cassette keeps of a request: enough to see which call it was. -/
def preview (r : LLM.Request) : Json :=
  let lastUser := r.messages.reverse.findSome? fun | .user t => some t | _ => none
  J.obj [("messages", toJson r.messages.length),
    ("tools", .arr (r.tools.map (Json.str ·.name)).toArray),
    ("user", .str ((lastUser.getD "").take 160).toString)]

def completionJson (c : LLM.Completion) : Json :=
  J.obj [("text", .str c.text), ("calls", .arr (c.calls.map toolCallJson).toArray),
    ("stopReason", .str c.stopReason),
    ("usage", J.obj [("input", toJson c.usage.inputTokens), ("output", toJson c.usage.outputTokens)])]

def toolCallOf (j : Json) : ToolCall :=
  { id := J.str j "id", name := J.str j "name", arguments := J.get j "arguments", extra := J.get j "extra" }

def completionOf (j : Json) : LLM.Completion :=
  { text := J.str j "text", calls := (J.arr j "calls").map toolCallOf, stopReason := J.str j "stopReason",
    usage := { inputTokens := J.nat (J.get j "usage") "input", outputTokens := J.nat (J.get j "usage") "output" } }

end Cassette

/-- One recorded model call. -/
structure Cassette.Entry where
  key       : String
  request   : Json
  /-- The completion, or why the call failed. -/
  result    : Except String LLM.Completion
  latencyMs : Nat := 0
  deriving Inhabited

namespace Cassette

def Entry.toJson (e : Entry) : Json :=
  J.obj [("key", .str e.key), ("request", e.request),
    match e.result with
    | .ok c => ("completion", completionJson c)
    | .error m => ("error", .str m),
    ("latency_ms", Lean.toJson e.latencyMs)]

def Entry.ofJson (j : Json) : Except String Entry := do
  let key ← j.getObjValAs? String "key"
  let result := match j.getObjVal? "completion" with
    | .ok c => .ok (completionOf c)
    | .error _ => .error (J.str j "error")
  pure { key, request := J.get j "request", result, latencyMs := J.nat j "latency_ms" }

/-- Read a cassette: one JSON entry per line, blank lines skipped. -/
def parse (text : String) : Except String (List Entry) :=
  (text.splitOn "\n").filter (!·.trimAscii.isEmpty) |>.mapM fun l => do
    Entry.ofJson (← Json.parse l)

/-- The entry for a call. -/
def Entry.of (req : LLM.Request) (r : Except AiError LLM.Completion) (ms : Nat) : Entry :=
  { key := keyOf req, request := preview req, result := r.mapError reprStr, latencyMs := ms }

/-! ## Recording and replaying -/

variable {es c w : List Sig} {α : Type}

/-- Emit one entry per model call `x` makes, with how long it took, and pass
the call on to whatever handles `LLM` further out. -/
def tape [Remove Clock es c] [Remove (Emit Entry) es w] : Pending (LLM :: es) α → Pending (LLM :: es) α
  | .pure a => .pure a
  | .suspend (.inl (.complete req)) k =>
    (Clock.timed (LLM.attempt req)).bind fun (ms, r) =>
      (Emit.emit (Entry.of req r ms)).bind fun _ => tape (k r)
  | .suspend (.inr u) k => .suspend (.inr u) fun x => tape (k x)

/-- Answer every call from `entries`, by key; a call the cassette does not
have is answered with an error (`cassette miss`). -/
def replay (entries : List Entry) (x : Pending (LLM :: es) α) : Pending es α :=
  let table := entries.foldl (fun (t : List (String × List Entry)) e =>
    match t.lookup e.key with
    | some _ => t.map fun (k, es) => if k == e.key then (k, es ++ [e]) else (k, es)
    | none => t ++ [(e.key, [e])]) []
  Pending.handleS (e := LLM) (fun _ a => .pure a)
    (fun (t : List (String × List Entry)) o k => match o with
      | .complete req =>
        let kk := keyOf req
        match t.lookup kk with
        | some (e :: rest) =>
          let t' := t.map fun (k', es) => if k' == kk then (k', if rest.isEmpty then [e] else rest) else (k', es)
          k t' (e.result.mapError AiError.badResponse)
        | _ => k t (.error (.badResponse s!"cassette miss: {kk}")))
    table x

/-- Write each entry as one JSON line to `h`, and count them in `count`. -/
def io (count : IO.Ref Nat) (h : Option IO.FS.Handle) : (o : (Emit Entry).Op) → IO ((Emit Entry).Ret o)
  | .emit e => do
    count.modify (· + 1)
    if let some h := h then
      h.putStrLn e.toJson.compress
      h.flush

end Cassette
end EleAi
