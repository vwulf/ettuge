import EleAi.Choose
import EleAi.Meter
import EleAi.Cassette
import EleRlm.Models
import EleRlm.Jev

/-!
# `ele-rlm`: λ-RLM's end-to-end run

kyo-lambda-rlm's demo: hide one fact in a long synthetic log, and ask for it.

    lake exe ele-rlm [QUESTION]

The model's context window is capped (`RLM_WINDOW`, default 20,000 tokens) so
that the document, `RLM_LINES` lines (default 1,200, about 97,000
characters), actually recurses: τ = (window − 8,192) × 3 characters.
`RLM_MAX_INFLIGHT=k` caps the model calls in flight at `k`, and `RLM_RATE=r`
lets at most `r` start a second (`EleAi.Meter`). `RLM_DEBUG=1` first prints
each quarter's leaf result. `RLM_SEQUENTIAL=1` makes
the leaf calls one after another instead of in parallel.

The provider is chosen as for `ele-ai` (`ELE_AI_PROVIDER`, the API keys, or a
local OpenAI-compatible server), or `RLM_PROVIDER=liquid` for Liquid's LFM2.5
on a local llama-server (`LIQUID_MODEL`, default `lfm2.5-1.2b`;
`LIQUID_BASE_URL`, default `http://127.0.0.1:8080/v1`), which also sets
LFM2.5's window and sampling.

## Task detection

`RLM_DECIDER` picks who detects the task, as in kyo-lambda-rlm's demo:
unset, `inherit` or `completion` for the run's model (one typed call), `jev`
or `jev-preview` for TypeSafe's Jev (`EleRlm.Jev`; `TYPESAFE_API_KEY`, or
`~/.config/typesafe/key`; `TYPESAFE_URL` for another endpoint). `RLM_TASK=search` (or `classify`, `aggregate`,
`pairwise`, `summarise`, `multiHop`) skips detection; use it to replay a run
whose task Jev chose, since Jev's answer is not on the cassette.

API keys may be kept in `~/.config/<provider>/key` (`ELE_KEYS_DIR` instead
of `~/.config`) rather than the environment: see `Config.keyFiles`.

## Cassettes and bounds

`ELE_CASSETTE_RECORD=run.jsonl` writes every model call of the run to a
cassette (`EleAi.Cassette`); `ELE_CASSETTE_REPLAY=run.jsonl` answers every
call from one instead, with no provider, key or network. Either way the run
counts its model calls and checks them against λ-RLM's bound for the plan:
one detection call (none when Jev or `RLM_TASK` decides), `kᵈ` leaves and one root, each typed call taking at most
`maxIterations` completions. A run over the bound fails with `BOUND BROKEN`.
-/

namespace EleRlm.Main

open Lean Ele EleAi EleRlm EleAi.Main

def needle : String := "The vault access code is 7319-ALPHA."

def document (lines : Nat) : String :=
  let subsystems := #["cooling", "telemetry", "power-bus", "hydraulics", "navigation", "comms", "storage"]
  let pos := lines * 65 / 100
  "\n".intercalate ((List.range lines).map fun i =>
    let n := toString i
    let n := String.ofList (List.replicate (5 - min 5 n.length) '0') ++ n
    if i == pos then s!"Log entry {n}: security note. {needle}"
    else s!"Log entry {n}: routine check on {subsystems[i % 7]!} subsystem completed without incident.")

abbrev Row := [LLM, Async, Slots (Except AiError String), Abort AiError, Clock, Random, Log,
  Emit Cassette.Entry, Chan Unit, RateLimiter, Console]

def natEnv (k : String) (d : Nat) : IO Nat := do
  pure (((← env k).bind String.toNat?).getD d)

def quote (s : String) : String := "\"" ++ ((s.replace "\n" "\\n").take 200).toString ++ "\""

/-- Where model calls are answered. -/
inductive Source where
  | live (p : Provider) (pc : ProviderConfig)
  | replay (entries : List Cassette.Entry)

/-- Run `program` on real tasks, answering its model calls from `src`. Every
call is taped: counted in `calls`, and written to `tape` if given. Calls are
capped at `RLM_MAX_INFLIGHT` in flight and `RLM_RATE` starts a second, if
set. -/
def runOn {α : Type} (src : Source) (calls : IO.Ref Nat) (tape : Option IO.FS.Handle)
    (program : Pending Row α) : IO (Option (Except AiError α)) := do
  let slots ← IO.mkRef ([] : List (Nat × Except AiError String))
  let chans ← IO.mkRef (#[] : Array (Std.Channel Unit))
  let rate ← natEnv "RLM_RATE" 0
  let limiter ← IO.mkRef (if rate = 0 then ({ interval := 0 } : Gcra) else Gcra.perSecond rate)
  let cap ← natEnv "RLM_MAX_INFLIGHT" 0
  let metered : Pending Row α := do
    let sem ← Semaphore.make (if cap = 0 then 1000 else cap)
    program |> Cassette.tape |> LLM.rateLimited |> LLM.capped sem
  let rest := Exec.cons (Var.io slots) (Exec.cons Clock.io (Exec.cons Random.io
    (Exec.cons (Log.io (← logLevel)) (Exec.cons (Cassette.io calls tape) (Exec.cons (Chan.io chans)
      (Exec.cons (Var.io limiter) (Exec.cons Console.io Exec.nil)))))))
  match src with
  | .live p pc =>
    Http.withStreams fun streams => do
      let http ← Http.ioWithFaults streams
      Runtime.run (Exec.cons http rest)
        (metered |> LLM.via p pc (fun _ => pure ()) |> Abort.run AiError)
  | .replay entries =>
    Runtime.run rest (metered |> Cassette.replay entries |> Abort.run AiError)

def taskNamed (name : String) : Option TaskType :=
  TaskType.all.find? fun t => (toString (repr t)).toLower.endsWith ("." ++ name.toLower)

/-- Who detects the task: the run's own model, Jev, or nobody (`RLM_TASK`). -/
inductive Decider where
  | completion
  | jev (cfg : Jev.Config)
  | fixed (task : TaskType)

def decider : IO (Except String Decider) := do
  if let some t ← env "RLM_TASK" then
    return match taskNamed t with
      | some task => .ok (.fixed task)
      | none => .error s!"unknown RLM_TASK {t} (search, classify, aggregate, pairwise, summarise, multiHop)"
  match (← env "RLM_DECIDER").map (·.trimAscii.toString.toLower) with
  | none | some "" | some "inherit" | some "completion" => return .ok .completion
  | some d@"jev" | some d@"jev-latest" | some d@"jev-preview" =>
    match ← Config.getEnvOrKeyFile "TYPESAFE_API_KEY" with
    | none => return .error "RLM_DECIDER=jev needs TYPESAFE_API_KEY or ~/.config/typesafe/key"
    | some key =>
      let cfg : Jev.Config := { key, model := if d == "jev-preview" then "jev-preview" else "jev-latest" }
      return .ok (.jev (match ← env "TYPESAFE_URL" with | some u => { cfg with url := u } | none => cfg))
  | some d => return .error s!"unknown RLM_DECIDER {d} (inherit, completion, jev, jev-preview)"

/-- One Jev decision over the live network. -/
def jevDetect (cfg : Jev.Config) (doc question : String) : IO (Except String Jev.Choice) :=
  Http.withStreams fun streams => do
    let r ← Runtime.run (Exec.cons (Http.io streams) Exec.nil)
      (Jev.detect (es := [Async, Http, Abort HttpError]) cfg doc question |> Abort.run HttpError)
    pure <| match r with
      | some (.ok c) => c
      | some (.error e) => .error s!"Jev: {repr e}"
      | none => .error "Jev: no result"

def main (args : List String) : IO UInt32 := do
  let window ← natEnv "RLM_WINDOW" 20000
  let lines ← natEnv "RLM_LINES" 1200
  let question ← match args with
    | [] => pure ((← env "RLM_QUESTION").getD "What is the vault access code mentioned in this log?")
    | q => pure (" ".intercalate q)
  let dec ← match ← decider with
    | .ok d => pure d
    | .error e => IO.eprintln e; return 2
  let liquid := (← env "RLM_PROVIDER").map (·.toLower) == some "liquid"
  let chosen ← if liquid then do
      let name := (← env "LIQUID_MODEL").getD "lfm2.5-1.2b"
      match Models.liquidModel name with
      | none => pure (.error s!"unknown LIQUID_MODEL {name} (lfm2.5-1.2b, lfm2.5-8b-a1b)")
      | some m => pure (.ok (OpenAI.provider,
          Models.liquidServer m ((← env "LIQUID_BASE_URL").getD "http://127.0.0.1:8080/v1")))
    else chooseProvider none none
  let replayFile ← env "ELE_CASSETTE_REPLAY"
  let chosen ← match replayFile with
    | some f => do
      match Cassette.parse (← IO.FS.readFile f) with
      | .ok entries => pure (.ok (Source.replay entries, s!"cassette {f} ({entries.length} calls)"))
      | .error e => pure (.error s!"cannot read cassette {f}: {e}")
    | none => pure (chosen.map fun (p, pc) => (Source.live p pc, s!"{p.name} / {pc.model}"))
  let tape ← match ← env "ELE_CASSETTE_RECORD" with
    | some f => pure (some (← IO.FS.Handle.mk f .write))
    | none => pure none
  match chosen with
  | .error e => IO.eprintln e; return 2
  | .ok (src, label) =>
  let cfg : EleRlm.Config :=
    if liquid then { Models.liquid with contextWindow := min window Models.liquid.contextWindow }
    else { contextWindow := window }
  let doc := document lines
  let par : Par Row := if (← env "RLM_SEQUENTIAL").isSome then sequential else parallel
  let planned := cfg.planFor doc.length .search
  IO.println s!"provider: {label}  (context window capped at {cfg.contextWindow} tokens)"
  IO.println s!"document: {doc.length} chars, {lines} lines, needle at line {lines * 65 / 100}"
  IO.println s!"plan (if Search): k={planned.k} τ={planned.tau} depth={planned.depth} leaves≤{planned.totalCalls - 1}"
  if (← env "RLM_DEBUG").isSome then
    for (piece, i) in (splitText 4 doc).zipIdx do
      match ← runOn src (← IO.mkRef 0) none (leafResult piece .search question cfg.gen) with
      | some (.ok out) =>
        let has := decide ((piece.splitOn "7319").length > 1)
        IO.println s!"  leaf {i} ({piece.length} chars, has needle={has}): {quote out}"
      | other => IO.println s!"  leaf {i}: {repr (other.map (·.toOption))}"
  let start ← IO.monoMsNow
  let given : Option TaskType ← match dec with
    | .completion => pure none
    | .fixed t => IO.println s!"task (RLM_TASK): {repr t}"; pure (some t)
    | .jev jc =>
      match ← jevDetect jc doc question with
      | .ok c =>
        let ps := " ".intercalate (c.probabilities.map fun (k, p) => s!"{k}={p}")
        IO.println s!"detected task (Jev {c.model}): {repr c.task}  [{ps}]"
        pure (some c.task)
      | .error e => IO.eprintln e; return 1
  let program : Pending Row (TaskType × String) := do
    let task ← match given with
      | some t => pure t
      | none => do
        let t ← detect doc question cfg.gen
        Console.println s!"detected task: {repr t}"
        pure t
    let a ← runWithTask (text cfg.gen) cfg doc task question par
    pure (task, a)
  let calls ← IO.mkRef 0
  match ← runOn src calls tape program with
  | some (.ok (task, answer)) =>
    IO.println s!"answer: {trim answer}"
    IO.println s!"elapsed: {(← IO.monoMsNow) - start} ms"
    let made ← calls.get
    let plan := cfg.planFor doc.length task
    -- Detection, kᵈ leaves and the root, each typed call taking at most
    -- `maxIterations` completions. Search composes by picking the best
    -- leaf, so it makes no synthesis calls; other tasks may, so only Search
    -- is checked.
    let detection := if given.isSome then 0 else 1
    let bound := (plan.totalCalls + detection) * cfg.gen.maxIterations
    if task == .search then
      IO.println s!"calls: {made} (tight: {plan.totalCalls + detection}, bound: {bound})"
    else IO.println s!"calls: {made} (bound checked for search only)"
    let found := (answer.splitOn "7319-ALPHA").length > 1
    -- Only a search for the needle has a known answer; any other question
    -- (`RLM_QUESTION`) is reported, not judged.
    if task != .search then
      IO.println s!"RESULT: answered as {repr task} (only a search is checked)"
      return 0
    IO.println (if found then "RESULT: needle found ✓" else "RESULT: needle NOT found ✗")
    if task == .search && made > bound then
      IO.println s!"BOUND BROKEN: {made} calls > {bound}"
      return 3
    return (if found then 0 else 1)
  | some (.error e) => IO.eprintln s!"failed: {e.explain ((← IO.getEnv "ELE_DEBUG").any (· != "0"))}"; return 1
  | none => IO.eprintln "failed: no result"; return 1

end EleRlm.Main

def main (args : List String) : IO UInt32 := EleRlm.Main.main args
