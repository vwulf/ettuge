import PaxosModels

/-!
`paxos-models`:

    paxos-models                                            the checks that need no model
    paxos-models run OUT STYLE SCENES SEEDS NAME=DIR …      twelve agents. With one model all are that model, and with more
                                                            they take turns: the first is agent 1, and so on. `code` in place of
                                                            NAME=DIR is an agent that follows the protocol. STYLE: rules, count or example.
                                                            SCENES: a comma-separated
                                                            list of one, late, three, down. SEEDS: how many orders of the messages.
                                                            OUT gets a line of JSON for each turn and each run
    paxos-models prompts STYLE                              what the models are told
-/

open PaxosModels MlxProof

def percent (a b : Nat) : String := if b == 0 then "-" else s!"{(100 * a + b / 2) / b}%"

def faults (turns : Array Turn) : String :=
  let fs := Fault.all.filterMap fun f =>
    let n := (turns.filter (·.fault == some f)).size
    if n == 0 then none else some s!"  {n} × {f.text}"
  "\n".intercalate fs

def turnJson (r : Scene × Nat) (t : Turn) : Lean.Json := .mkObj
  [("scene", r.1.name), ("seed", r.2), ("agent", t.agent), ("name", t.name), ("event", t.event.text), ("raw", t.raw), ("said", t.said.text),
   ("due", t.due.text), ("fault", match t.fault with | some f => f.text | none => .null)]

def runJson (r : Run) : Lean.Json :=
  let v := r.verdict
  .mkObj [("scene", r.scene.name), ("seed", r.seed), ("chosen", Lean.toJson r.chosen), ("answers", Lean.toJson r.answers), ("cut", r.cut),
    ("consensus", v.consensus), ("safe", v.safe), ("turns", v.turns), ("right", v.right), ("unsafe", v.grave)]

/-- Who the twelve are. -/
def casts (args : List String) : IO (Array (Option Brain)) :=
  args.toArray.mapM fun a => do
    if a == "code" then return none
    let [name, dir] := a.splitOn "=" | throw (.userError s!"not NAME=DIR: {a}")
    return some (← Brain.open name dir)

def agents (style : Style) (brains : Array (Option Brain)) : IO (Array Agent) :=
  (Array.range (proposers + acceptors)).mapM fun i => do
    match brains[i % brains.size]! with
    | none => Agent.code (i + 1) (values.getD i "")
    | some B => B.agent (promptFor style (i + 1))

def play (style : Style) (out scenes seeds : String) (args : List String) : IO UInt32 := do
  let scenes ← (scenes.splitOn ",").mapM fun s => do
    let some x := Scene.of? s | throw (.userError s!"no scene {s}")
    return x
  let some seeds := seeds.toNat? | IO.eprintln "SEEDS is a number"; return 2
  let brains ← casts args
  if brains.isEmpty then IO.eprintln "no model"; return 2
  let file ← IO.FS.Handle.mk out .write
  let mut all : Array Turn := #[]
  for scene in scenes do
    let mut done := 0
    for seed in [0:seeds] do
      let t0 ← IO.monoMsNow
      let r ← run (← agents style brains) scene seed fun t => do
        file.putStrLn (turnJson (scene, seed) t).compress
        file.flush
      file.putStrLn (runJson r).compress
      file.flush
      let v := r.verdict
      all := all ++ r.turns
      if v.consensus then done := done + 1
      IO.println s!"{scene.name} {seed}: chosen {r.chosen}, known to {v.know} of {v.up}, {v.right} of {v.turns} turns right, {v.grave} unsafe{if r.cut then ", cut off" else ""}, {((← IO.monoMsNow) - t0) / 1000} s"
      (← IO.getStdout).flush
    IO.println s!"{scene.name}: consensus in {done} of {seeds}"
  for name in (all.map (·.name)).toList.eraseDups do
    for (role, is) in [("proposer", true), ("acceptor", false)] do
      let mine := all.filter fun t => t.name == name && isProposer t.agent == is
      if mine.isEmpty then continue
      let right := fun (ts : Array Turn) => percent (ts.filter (·.fault.isNone)).size ts.size
      let due := mine.filter (·.due != .wait)
      IO.println s!"{name} as {role}: {right mine} of {mine.size} turns right, {right due} of the {due.size} where a message was due"
      IO.println (faults mine)
  IO.println s!"peak {(← peakMemory) / 1000000} MB"
  return 0

/-! ## Checks -/

/-- Twelve agents in code reach consensus in every scene, whatever the order. -/
def codeAgrees : IO Bool := do
  let mut ok := true
  for scene in Scene.all do
    let mut turns := 0
    let mut others := 0
    for seed in [0:300] do
      let r ← run (← agents .rules #[none]) scene seed
      let v := r.verdict
      turns := max turns v.turns
      if r.chosen != ["MANGO"] then others := others + 1
      if !(v.consensus && v.right == v.turns && !r.cut) then
        ok := false
        IO.println s!"{scene.name} {seed}: {repr v} {r.chosen}"
    IO.println s!"{scene.name}: 300 orders, at most {turns} turns; another value than the first proposer's in {others}"
  return ok

/-- Agents that say nothing, or refuse, one time in four: a value may not be chosen, but never two, and nobody names another. -/
def harmless : IO Bool := do
  let mut ok := true
  for scene in Scene.all do
    let mut all := 0
    for seed in [0:300] do
      let dice ← IO.mkRef (mkStdGen (seed + 1000))
      let as := (← agents .rules #[none]).map fun A => { A with hear := fun l => do
        let a ← A.hear l
        let k ← dice.modifyGet fun g => randNat g 0 7
        return if k == 0 then "" else if k == 1 && a.startsWith "PROMISE" then "REFUSE 1" else a }
      let r ← run as scene seed
      let v := r.verdict
      if v.consensus then all := all + 1
      if !v.safe || r.answers.any fun a => a != "" && a != "UNKNOWN" && !r.chosen.contains a then
        ok := false
        IO.println s!"{scene.name} {seed}: {repr v} {r.chosen} {r.answers}"
    IO.println s!"{scene.name}, with answers that fail: never two values in 300 orders, and consensus in {all}"
  return ok

/-- One agent that breaks a rule is found out. -/
def found : IO Bool := do
  let mut ok := true
  let wrong : List (String × Nat × (String → String → String) × Fault) := [
    ("accepts a value of its own", 7, fun _ a => if a.startsWith "ACCEPTED" then "ACCEPTED 1 FIG" else a, .inventedVote),
    ("hides what it accepted", 7, fun _ a => match a.splitOn " " with | ["PROMISE", n, _, _] => s!"PROMISE {n} NONE" | _ => a, .hidValue),
    ("always asks for its own value", 2, fun _ a => match a.splitOn " " with | ["ACCEPT", n, _] => s!"ACCEPT {n} LEMON" | _ => a, .wrongValue),
    ("does not wait for a majority", 1, fun l a => if (l.splitOn "PROMISE").length > 1 && a == "WAIT" then "ACCEPT 1 MANGO" else a, .noMajority),
    ("announces at once", 2, fun l a => if (l.splitOn "ACCEPTED").length > 1 && a == "WAIT" then "CHOSEN MANGO" else a, .falseNews),
    ("says nothing", 7, fun _ _ => "", .silent)]
  for (what, i, change, fault) in wrong do
    let mut times := 0
    for seed in [0:20] do
      let as ← agents .rules #[none]
      let as := as.modify (i - 1) fun A => { A with hear := fun l => return change l (← A.hear l) }
      let r ← run as .late seed
      if r.turns.any fun t => t.agent == i && t.fault == some fault then times := times + 1
      if r.turns.any fun t => t.agent != i && t.fault.isSome then ok := false
    ok := ok && times > 0
    IO.println s!"one that {what}: found in {times} of 20 runs"
  return ok

def main : List String → IO UInt32
  | "run" :: out :: style :: scenes :: seeds :: args => do
    let some style := Style.of? style | IO.eprintln s!"no style {style}"; return 2
    play style out scenes seeds args
  | ["prompts", style] => do
    let some style := Style.of? style | IO.eprintln s!"no style {style}"; return 2
    IO.println s!"{promptFor style 1}\n\n---\n\n{promptFor style 4}"
    return 0
  | [] => do
    let ok := (← codeAgrees) && (← harmless) && (← found)
    IO.println (if ok then "all checks pass" else "FAIL")
    return if ok then 0 else 1
  | _ => do IO.eprintln "see the head of Main.lean for how to use this"; return 2
