import EleRlm.Rlm
import EleRlm.Models
import EleAi.Cassette

/-!
# Tests

kyo-lambda-rlm's tests, ported, and the behaviour its live runs against real
models led to, checked against fake models. Everything is pure: the model is
`LLM.record` with a function that answers by what it is asked, so a run's
every request can be inspected and counted. The build fails if any `#guard`
does.
-/

namespace EleRlm.Tests

open Lean Ele EleAi EleRlm

/-! ## SPLIT, PEEK, CONCAT, CROSS, REDUCE -/

-- SPLIT divides a prompt into k equal chunks.
#guard (splitText 4 (String.ofList (List.replicate 100 'a'))).map (·.length) == [25, 25, 25, 25]
-- Every chunk is strictly smaller than the original (the termination invariant; proved as
-- `length_lt_of_mem_split`).
#guard (splitText 2 (String.ofList (List.replicate 200 'x'))).all (·.length < 200)
-- Non-divisible lengths: nothing lost, at most k pieces (proved: `flatten_split`, `length_split_le`).
#guard (splitText 3 "aaaaaaa").map (·.length) == [3, 3, 1]
-- k below 2 is read as 2, instead of failing as kyo-lambda-rlm's `require` does.
#guard (splitText 1 "hello").length == 2

#guard peek "Hello, World!" 0 5 == "Hello"
#guard peek "short" 0 9999 == "short"

#guard concat ["foo", "bar", "baz"] == "foo\n\n---\n\nbar\n\n---\n\nbaz"

#guard (cross ["a", "b"] ["1", "2"]).length == 4
#guard (cross ["a", "b"] ["1", "2"]).contains ("a", "1") && (cross ["a", "b"] ["1", "2"]).contains ("b", "2")
-- Symbolic: 100 items make 10,000 pairs and no model call.
#guard (cross (List.range 100) (List.range 100)).length == 10000

-- Best selects the longest non-blank result, and "" when all are blank.
#guard reduce .best ["short", "much longer answer here", "medium"] == "much longer answer here"
#guard reduce .best ["  ", ""] == ""
#guard reduce .concat ["a", "b"] == "a\n\n---\n\nb"

/-! ## The plan (Theorems 1 and 4) -/

#guard (plan 1000 32000 .classify).depth == 0 && (plan 1000 32000 .classify).k == 2
-- n/τ = 4, so d = ⌈log₂ 4⌉ = 2, and N(n) = 2² + 1 = 5.
#guard plan 128000 32000 .aggregate == { k := 2, tau := 32000, depth := 2, compose := .merge }
#guard (plan 128000 32000 .classify).totalCalls == 5
-- One character over τ·2 needs a third level.
#guard (plan 64001 32000 .classify).depth == 2 && (plan 64000 32000 .classify).depth == 1
#guard TaskType.all.map TaskType.composeOp == [.best, .concat, .merge, .cross, .synth, .synth]

-- The tree for n = 128,000 and τ = 32,000 has exactly 2² leaves, each within τ, reading the
-- text once (all three proved for every input; here, computed).
def bigText : List Char := List.replicate 128000 'x'
#guard (build 2 32000 bigText).leaves.length == 4
#guard (build 2 32000 bigText).leaves.all (·.length ≤ 32000)

-- The bound is exact for powers of two and an upper bound otherwise.
#guard (build 2 10 (List.replicate 41 'x')).leaves.length == 5 &&
  branching 2 ^ depth 41 10 2 == 8

/-! ## Root combination -/

-- CROSS pairs the distinct labels across partial results.
#guard ((combine .cross [concat ["a", "b"], "b", "c"]).splitOn "\n") ==
  ["(a | b)", "(a | c)", "(b | a)", "(b | c)", "(c | a)", "(c | b)"]
-- Best keeps every chunk in play (kyo-lambda-rlm's fix of `results.head`).
#guard combine .best ["x", "the real answer"] == "the real answer"

/-! ## Evidence framing (kyo-lambda-rlm issue #1) -/

#guard let s := evidenceInstruction "What is the vault code?"
  (s.splitOn "partial results").length > 1 && (s.splitOn "not available").length > 1 &&
  (s.splitOn "Task: What is the vault code?").length > 1
#guard ((evidenceInstruction "If this text has no code, reply empty.").splitOn "means the original document").length > 1
#guard ((evidenceInstruction "").splitOn "Task: ").length > 1

/-! ## Search leaves (issue #2) -/

#guard findingText { found := false, answer := "No vault access code appears in this log, entries 0-299 …" } == ""
#guard findingText { found := true, answer := " 7319-ALPHA \n" } == "7319-ALPHA"
-- Best picks the real answer once the long non-answers are dropped.
#guard combine .best ([
    { found := false, answer := String.join (List.replicate 5 "No vault access code appears in this log. ") },
    { found := true, answer := "The vault access code is 7319-ALPHA." },
    { found := false, answer := String.join (List.replicate 5 "There is no vault access code in this log. ") }
  ].map findingText) == "The vault access code is 7319-ALPHA."
#guard let s := findingInstruction "Find the code."
  (s.splitOn "Find the code.").length > 1 && (s.splitOn "`found`").length > 1

/-! ## The leaf threshold, and Liquid's local models -/

#guard leafThreshold 200000 == (200000 - reservedTokens) * charsPerToken
#guard leafThreshold 1000 == 1024 * charsPerToken
#guard Models.liquid.contextWindow == 32768 &&
  leafThreshold Models.liquid.contextWindow == (32768 - reservedTokens) * charsPerToken
-- An explicit answer ceiling: a runaway tool-call string otherwise runs until the timeout.
#guard Models.liquid.gen.maxTokens == some 512 && Models.liquid.gen.temperature == some 0.3
#guard (Models.liquidServer "lfm2.5-1.2b").baseUrl == "http://127.0.0.1:8080/v1"
#guard Models.liquidModel "lfm2.5-1.2b" == some "LFM2.5-1.2B-Instruct"
#guard Models.liquidModel " LFM2.5-1.2B-Instruct " == some "LFM2.5-1.2B-Instruct"
#guard Models.liquidModel "lfm2.5-8b-a1b" == some "LFM2.5-8B-A1B"
#guard Models.liquidModel "lfm9" == none

/-! ## Task detection's wording -/

-- Every task type is an option with its description.
#guard let s := (JsonSchema.of TaskType).compress
  TaskType.all.all fun t => (s.splitOn s!"`{(toJson t).compress.drop 1 |>.dropEnd 1}`:").length > 1

/-- The field names a question refers to, in backquotes. -/
def refs (s : String) : List String :=
  ((s.splitOn "`").zipIdx.filter (·.2 % 2 == 1)).map (·.1)

def stateOf (msg : String) : Json :=
  match msg.splitOn "\n\n" with
  | _ :: rest => (Json.parse ("\n\n".intercalate rest)).toOption.getD .null
  | [] => .null

-- The questions refer only to fields the state has.
#guard let m := detectionMessage "doc" "q"
  (refs (detectionQuestion ++ previewNote)).all fun f => ((stateOf m).getObjVal? f).toOption.isSome
#guard let m := detectionMessage "doc" ""
  (refs (detectionQuestionInDocument ++ previewNote)).all fun f => ((stateOf m).getObjVal? f).toOption.isSome
-- The preview is the first 500 characters.
#guard ((stateOf (detectionMessage (String.ofList (List.replicate 900 'z')) "")).getObjValAs? String "document_start").toOption.map (·.length) == some 500

/-! ## A fake model

It answers as a capable model would, by what it is asked: detection by
keywords; a Search leaf by whether its text holds the needle; a call on
combined evidence by what the evidence says. Every request is recorded. -/

def needle : String := "The vault access code is 7319-ALPHA."
def contains (s t : String) : Bool := (s.splitOn t).length > 1

def systemOf (r : LLM.Request) : String :=
  r.messages.foldl (fun acc m => match m with | .system t => acc ++ t | _ => acc) ""

def userOf (r : LLM.Request) : String :=
  r.messages.foldl (fun acc m => match m with | .user t => t | _ => acc) ""

def resultSchema (r : LLM.Request) : Json :=
  match r.tools.find? (·.name == "result") with
  | some t => (t.inputSchema.getObjValD "properties").getObjValD "result"
  | none => .null

def answer (args : Json) : LLM.Completion :=
  { text := "", calls := [{ id := "c0", name := "result", arguments := Json.mkObj [("result", args)] }] }

/-- A capable model. -/
def capable (r : LLM.Request) : Except AiError LLM.Completion :=
  let user := userOf r
  let schema := resultSchema r
  if (schema.getObjVal? "enum").toOption.isSome then
    .ok (answer (if contains user "ummar" then "summarise" else if contains user "pairs" then "pairwise" else "search"))
  else if ((schema.getObjValD "properties").getObjVal? "found").toOption.isSome then
    .ok (answer (if contains user "7319-ALPHA" then json% {"found": true, "answer": "The vault access code is 7319-ALPHA."}
      else Json.mkObj [("found", false), ("answer", "")]))
  else if contains (systemOf r) "You are combining partial results" then
    .ok { text := if contains user "7319-ALPHA" then "7319-ALPHA" else s!"[combined {user.length} chars]" }
  else .ok { text := s!"[read {user.length} chars]" }

/-- The demo's document: one needle in a long routine log. -/
def logDoc (lines : Nat) : String :=
  let subsystems := #["cooling", "telemetry", "power-bus", "hydraulics", "navigation", "comms", "storage"]
  let pos := lines * 65 / 100
  "\n".intercalate ((List.range lines).map fun i =>
    let n := toString i
    let n := String.ofList (List.replicate (5 - min 5 n.length) '0') ++ n
    if i == pos then s!"Log entry {n}: security note. {needle}"
    else s!"Log entry {n}: routine check on {subsystems[i % 7]!} subsystem completed without incident.")

def question : String := "What is the vault access code mentioned in this log?"

/-- The demo's window: 20,000 tokens, so τ = (20,000 − 8,192)·3 = 35,424 characters. -/
def demoCfg : EleRlm.Config := { contextWindow := 20000 }

abbrev Row := [LLM, Abort AiError]

def runSeq {α : Type} (model : LLM.Request → Except AiError LLM.Completion) (x : Pending Row α) :
    Except AiError (List LLM.Request × α) :=
  x |> LLM.record model |> Abort.run AiError |> Pending.run

def doc := logDoc 1200
#guard doc.length > 90000
#guard (demoCfg.planFor doc.length .search).depth == 2

/-! ## The demo, end to end -/

def demo := runSeq capable (EleRlm.run text demoCfg doc question)

-- The needle is found.
#guard match demo with | .ok (_, a) => a == "7319-ALPHA" | _ => false
-- 1 detection + 4 leaves + 1 root: the paper's kᵈ + 1, plus detection.
#guard match demo with | .ok (reqs, _) => reqs.length == 1 + 4 + 1 | _ => false
#guard match demo with
  | .ok (reqs, _) => reqs.length == 1 + (demoCfg.planFor doc.length .search).totalCalls | _ => false
-- Every call is on a conversation of its own: a system message (if any) and one user message.
#guard match demo with
  | .ok (reqs, _) => reqs.all fun r => r.messages.length ≤ 2 | _ => false
-- Detection is first, offers only `result`, and must call it.
#guard match demo with
  | .ok (r :: _, _) => r.tools.map (·.name) == ["result"] && r.toolChoice == .required | _ => false
-- Each leaf asks for a Finding, with the found-flag instruction.
#guard match demo with
  | .ok (reqs, _) => ((reqs.drop 1).take 4).all fun r =>
      contains (systemOf r) "Set `found` to true only if" && contains (systemOf r) question
  | _ => false
-- The leaves read the whole document, in order, once.
#guard match demo with
  | .ok (reqs, _) => String.join (((reqs.drop 1).take 4).map userOf) == doc | _ => false
-- The root reads only the evidence and is told so (issue #1).
#guard match demo with
  | .ok (reqs, _) => match reqs.getLast? with
    | some r => contains (systemOf r) "You are combining partial results" && userOf r == needle
    | none => false
  | _ => false

-- With the task known, there is no detection call.
#guard match runSeq capable (runWithTask text demoCfg doc .search question) with
  | .ok (reqs, a) => reqs.length == 5 && a == "7319-ALPHA" | _ => false

-- A typed root: the answer comes back through the `result` tool.
#guard match runSeq (fun r =>
    if r.tools.isEmpty then capable r
    else if contains (systemOf r) "You are combining partial results" then .ok (answer (json% {"found": true, "answer": "7319-ALPHA"}))
    else capable r) (runWithTask (typed Finding) demoCfg doc .search question) with
  | .ok (_, f) => f == { found := true, answer := "7319-ALPHA" } | _ => false

/-! ## In parallel fibers -/

abbrev ParRow := [Async, LLM, Slots (Except AiError String), Abort AiError]

-- The model is handled outside the scheduler, so it sees every fiber's calls.
def runPar {α : Type} (model : LLM.Request → Except AiError LLM.Completion) (x : Pending ParRow α) :
    Except AiError (List LLM.Request × Option α) :=
  (x |> Async.run 100000 |> LLM.record model |> Var.run ([] : List (Nat × Except AiError String))
    |> Abort.run AiError |> Pending.run).map (·.2)

def demoPar := runPar capable (EleRlm.run text demoCfg doc question (par := parallel))

-- The same answer and the same calls as in sequence.
#guard match demoPar with | .ok (reqs, some a) => a == "7319-ALPHA" && reqs.length == 6 | _ => false
#guard match demo, demoPar with
  | .ok (r1, _), .ok (r2, _) => (r1.map userOf).toArray.qsort (· < ·) == (r2.map userOf).toArray.qsort (· < ·)
  | _, _ => false

/-! ## Other tasks -/

-- Summarise: each internal node that fits τ makes one synthesis call. 1 + 4 leaves + 2 nodes + 1 root.
def summary := runSeq capable (EleRlm.run text demoCfg doc "Summarise this log.")
#guard match summary with | .ok (reqs, _) => reqs.length == 1 + 4 + 2 + 1 | _ => false

/-! ### Summarise: every chunk keeps its place

A live Gemini run summarised each subsystem correctly but said the log held
only entries 300–599, one quarter of it: a leaf had described its chunk as
"this log", and the synthesis, told that partial results are reliable
findings about the document, took that chunk's extent for the document's.
Now a summary leaf is told which chunk of how many it reads, and every
synthesis reads each result under the chunks it covers.

`chronicler` answers as such a model does: a leaf states the entries it
read, calling them "this log" unless told it reads one chunk; a synthesis
echoes what it was given. -/

/-- The first and last entry numbers in a piece of the log. -/
def entryRange (t : String) : String × String :=
  let ns := (t.splitOn "Log entry ").drop 1 |>.map (fun x => (x.take 5).toString)
  (ns.headD "?", ns.getLastD "?")

def chronicler (r : LLM.Request) : Except AiError LLM.Completion :=
  let user := userOf r
  if (resultSchema r).getObjVal? "enum" |>.toOption |>.isSome then .ok (answer "summarise")
  else if contains (systemOf r) "You are combining partial results" then .ok { text := user }
  else
    let (a, b) := entryRange user
    .ok { text := if contains (systemOf r) "You are reading chunk"
      then s!"This chunk holds entries {a}–{b}." else s!"This log holds entries {a}–{b}." }

def summarised := runSeq chronicler (runWithTask text demoCfg doc .summarise "Summarise this log.")

def isSynth (r : LLM.Request) : Bool := contains (systemOf r) "You are combining partial results"
def synthCalls (reqs : List LLM.Request) : List LLM.Request := reqs.filter isSynth
def leafCalls (reqs : List LLM.Request) : List LLM.Request := reqs.filter (!isSynth ·)

-- 4 leaves, 2 node syntheses, 1 root, as before.
#guard match summarised with | .ok (reqs, _) => (leafCalls reqs).length == 4 && (synthCalls reqs).length == 3 | _ => false
-- Each leaf is told which chunk of four it reads, in order, and still reads the document once, in order.
#guard match summarised with
  | .ok (reqs, _) => ((leafCalls reqs).zip [1, 2, 3, 4]).all (fun (r, i) => contains (systemOf r) s!"chunk {i} of 4")
      && String.join ((leafCalls reqs).map userOf) == doc
  | _ => false
-- No leaf calls its chunk the whole log.
#guard match summarised with
  | .ok (_, a) => !contains a "This log holds" && contains a "This chunk holds entries 00000–" | _ => false
-- Each node's synthesis reads its two chunks under their headings; the root reads both halves under theirs.
#guard match summarised with
  | .ok (reqs, _) => match (synthCalls reqs).map userOf with
    | [n1, n2, root] =>
      n1.startsWith "[Chunk 1 of 4]\n" && contains n1 "[Chunk 2 of 4]\n" &&
      n2.startsWith "[Chunk 3 of 4]\n" && contains n2 "[Chunk 4 of 4]\n" &&
      root.startsWith "[Chunks 1–2 of 4]\n" && contains root "[Chunks 3–4 of 4]\n"
    | _ => false
  | _ => false
-- Every synthesis is told that a stated extent is its own chunks'. A node is told it holds only its
-- chunks and must not call them the whole log (a live run's node called its half "the full log", and
-- the root believed it); only the root is told the results cover the whole document.
#guard match summarised with
  | .ok (reqs, _) => match synthCalls reqs with
    | [n1, n2, root] => [n1, n2, root].all (fun r => contains (systemOf r) coverageNote) &&
      contains (systemOf n1) "from chunks 1–2 of 4 only" && contains (systemOf n2) "from chunks 3–4 of 4 only" &&
      !contains (systemOf n1) "cover all 4 chunks" && contains (systemOf root) "cover all 4 chunks" &&
      !contains (systemOf root) "only, not the whole document"
    | _ => false
  | _ => false
-- The answer spans the log, first entry to last, with every chunk in it under its heading.
#guard match summarised with
  | .ok (_, a) => contains a "entries 00000–" && contains a "–01199." &&
      [1, 2, 3, 4].all fun i => contains a s!"[Chunk {i} of 4]"
  | _ => false
-- Headings count the leaves, so an uneven tree still numbers its chunks 1..n.
#guard labelParts 3 (spans 0 [.leaf ['a'], .node [.leaf ['b'], .leaf ['c']]]) ["x", "y"]
  == "[Chunk 1 of 3]\nx" ++ separator ++ "[Chunks 2–3 of 3]\ny"
-- Search is untouched: its leaves get no chunk note, so committed Search cassettes still replay.
#guard match demo with
  | .ok (reqs, _) => ((reqs.drop 1).take 4).all fun r => !contains (systemOf r) "You are reading chunk" | _ => false

-- Pairwise: the root reads the CROSS of the leaves' distinct results.
def pairs := runSeq (fun r => if (resultSchema r).getObjVal? "enum" |>.toOption |>.isSome then .ok (answer "pairwise")
    else if r.messages.length == 2 && !contains (systemOf r) "combining" then
      .ok { text := if contains (userOf r) "7319" then "security" else "routine" }
    else .ok { text := userOf r }) (EleRlm.run text demoCfg doc "Which pairs of entry kinds conflict?")
#guard match pairs with | .ok (_, a) => a == "(routine | security)\n(security | routine)" | _ => false

/-! ## Failures -/

-- A model that never answers a typed call: a typed failure after `maxIterations`, not a hang.
#guard match runSeq (fun _ => .ok { text := "no idea" }) (EleRlm.run text { demoCfg with gen := { maxIterations := 2 } } doc question) with
  | .error (.noResult 2 _) => true | _ => false
-- A failing leaf in a parallel run fails the run, with its error.
#guard match runPar (fun r => if contains (userOf r) "Log entry 00700" then .error (.badResponse "boom") else capable r)
    (EleRlm.run text demoCfg doc question (par := parallel)) with
  | .error (.badResponse "boom") => true | _ => false

/-! ## A model that cannot call tools

kyo-lambda-rlm found that small local models (Liquid's LFM2.5 under
llama.cpp) answer a forced tool call with prose. Here, only typed calls force
a tool: every other leaf, synthesis and a text root are plain completions, so
a task that needs no typed answer runs on such a model. -/

def prose (r : LLM.Request) : Except AiError LLM.Completion := .ok { text := s!"[{(userOf r).length} chars]" }

#guard match runSeq prose (runWithTask text demoCfg doc .classify) with
  | .ok (reqs, a) => reqs.length == 5 && reqs.all (·.tools.isEmpty) && contains a "chars]" | _ => false
-- A typed call still needs the tool, or text that parses as the answer.
#guard match runSeq (fun _ => .ok { text := "{\"found\": true, \"answer\": \"x\"}" })
    (subM (es := Row) Finding {} "" "q") with
  | .ok (_, f) => f.found | _ => false

/-! ## Cassettes: record, then replay in any order

A parallel run is taped under a pure model, then replayed from its cassette
with the entries reversed: calls are found by key, not by position, so the
answer and the number of calls come out the same. -/

abbrev TapeRest := [Async, Slots (Except AiError String), Abort AiError, Clock, Emit Cassette.Entry]
abbrev TapeRow := LLM :: TapeRest

/-- Tape `x`'s calls, answered by `answer`: the cassette, and the result. -/
def tapeWith {α : Type} (answer : Pending TapeRow α → Pending TapeRest α) (x : Pending TapeRow α) :
    Except AiError (List Cassette.Entry × Option α) :=
  let (entries, _, r) := x |> Cassette.tape |> answer |> Async.run 100000
    |> Var.run ([] : List (Nat × Except AiError String)) |> Abort.run AiError |> Clock.runTest 0
    |> Emit.run |> Pending.run
  r.map fun (_, a) => (entries, a)

def taped := tapeWith (LLM.runWith capable) (EleRlm.run text demoCfg doc question (par := parallel))

#guard match taped with | .ok (entries, some a) => entries.length == 6 && a == "7319-ALPHA" | _ => false

def replayed := match taped with
  | .ok (entries, _) => tapeWith (Cassette.replay entries.reverse) (EleRlm.run text demoCfg doc question (par := parallel))
  | .error e => .error e

#guard match replayed with | .ok (entries, some a) => entries.length == 6 && a == "7319-ALPHA" | _ => false
-- A cassette round-trips through its JSON lines.
#guard match taped with
  | .ok (entries, _) => match Cassette.parse ("\n".intercalate (entries.map (·.toJson.compress))) with
    | .ok back => back.map (·.key) == entries.map (·.key) | .error _ => false
  | _ => false
-- A different question is a different key: the replay reports a miss.
#guard match taped with
  | .ok (entries, _) =>
    match tapeWith (Cassette.replay entries) (EleRlm.run text demoCfg doc "Who wrote this log?" (par := parallel)) with
    | .error (.badResponse m) => m.startsWith "cassette miss" | _ => false
  | _ => false

end EleRlm.Tests
