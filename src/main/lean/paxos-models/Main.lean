import PaxosModels
import LMProof.Tamev

/-!
`paxos-models`:

    paxos-models                                            the checks that need no model
    paxos-models run OUT STYLE SCENES SEEDS NAME=DIR …      twelve agents. With one model all are that model, and with more
                                                            they take turns: the first is agent 1, and so on. `code` in place of
                                                            NAME=DIR is an agent that follows the protocol. STYLE: rules, count, example, notes, think, plain, shown, guarded or brief;
                                                           also brief-unguarded, rules-guarded, example-guarded, brief-role, brief-event and brief-event-unguarded.
                                                           In place of NAME=DIR, `first` always picks the first message on offer in the last three,
                                                           and `tiny` is the network of 41 numbers, which is told nothing.
                                                            SCENES: a comma-separated
                                                            list of one, late, three, down, restarts, split. SEEDS: how many orders of the messages.
                                                            NAME=run:COMMAND is a model in another program, as scripts/talker.py.
                                                            OUT gets a line of JSON for each turn and each run
    paxos-models list OUT STYLE SCENES SEEDS NAME=DIR …     the same for a list of three values; STYLE: brief, brief-unguarded, brief-event or brief-event-unguarded
    paxos-models lists                                      the checks for lists, without a model
    paxos-models quiz OUT STYLE EACH NAME=DIR …             single turns in place of runs: EACH of every kind that comes up. STYLE: notes, think, plain, shown, guarded or brief
    paxos-models changed OUT EACH [--think] [--telling] [--forms=words,lean,bare,facts,proofs] [--examples=none,fair,near,usual] NAME=DIR …
                                                           the same questions under the usual rules and under changed ones, told in words
                                                           or in Lean; --telling leaves out questions that no changed rule answers differently
    paxos-models changed-table FILE …                      what came out of that, in one table
    paxos-models steer OUT [--need] [--order] [--pick] [--strengths=1,3] NAME=DIR …   the rule as an edit of what the model kept of its prompt, and the same questions
    paxos-models changed-lean                              the texts in Lean of that, with what is due as checks
    paxos-models judge FILE …                               judge the answers in such files again, with today's rules
    paxos-models killed RUNS                               twelve processes that are killed at random, with their notes on the drive
    paxos-models tamev DIR EACH OUT                        a decision model on single turns; DIR as from ../lmproof/scripts/fetch-tamev.sh
    paxos-models choose OUT EACH NAME=DIR …                 models that choose: single turns with the rules kept and read anew, and changed rules
    paxos-models changed-turns OUT EACH                     the questions about changed rules, for scripts/decider.py
    paxos-models turns OUT EACH                             single turns with a choice, EACH of every kind, for scripts/decider.py
    paxos-models tiny UNITS SEEDS STEPS SCALE FAR           train such a network, until one is right in every trial
    paxos-models lean proofs|claims                         the protocol in Lean, to put before the prompt: with its proofs, or only what
                                                            they prove
    paxos-models prompts STYLE                              what the models are told
-/

open PaxosModels MlxProof

def percent (a b : Nat) : String := if b == 0 then "-" else s!"{(100 * a + b / 2) / b}%"

def faults (turns : Array Turn) : String :=
  let fs := Fault.all.filterMap fun f =>
    let n := (turns.filter (·.fault == some f)).size
    if n == 0 then none else some s!"  {n} × {f.text}"
  "\n".intercalate fs

inductive Mind where
  | code
  | brain (B : Brain)
  | outside (O : Outside)
  /-- Always picks the first of the messages on offer, which is the one that goes ahead. What it gets done is not the work of a model. -/
  | first
  /-- The network of 41 numbers in `PaxosModels/Tiny.lean`. -/
  | tiny

def Mind.name : Mind → String | .code => "code" | .brain B => B.name | .outside O => O.name | .first => "first" | .tiny => "tiny"

/-- Who the twelve are. A model that is named twice is in memory once. -/
def casts (args : List String) : IO (Array Mind) := do
  let mut out : Array Mind := #[]
  for a in args do
    if a == "code" then out := out.push .code; continue
    if a == "first" then out := out.push .first; continue
    if a == "tiny" then out := out.push .tiny; continue
    let name :: where_ := a.splitOn "=" | throw (.userError s!"not NAME=DIR: {a}")
    let where_ := "=".intercalate where_
    if where_ == "" then throw (.userError s!"not NAME=DIR: {a}")
    match out.find? (·.name == name) with
    | some M => out := out.push M
    | none => out := out.push (← if where_.startsWith "run:" then Mind.outside <$> Outside.open name (where_.drop 4).toString else Mind.brain <$> Brain.open name where_)
  return out

def agents (style : Style) (minds : Array Mind) : IO (Array Agent) :=
  (Array.range (proposers + acceptors)).mapM fun i => do
    match minds[i % minds.size]? with
    | none | some .code => Agent.code (i + 1) (value (i + 1))
    | some .tiny => return { ← Agent.code (i + 1) (value (i + 1)) (how := Tiny.said Tiny.small) with name := "tiny" }
    | some .first => return { name := "first", hear := fun _ => return "", ask := fun l => return if (l.splitOn "UNKNOWN").length > 1 then "UNKNOWN" else ((l.splitOn ": ").getLastD "").replace "." "", pick := some fun _ xs => return xs.headD "" }
    | some (.brain B) => B.agent (promptFor style (i + 1)) style.noted (style == .think)
    | some (.outside O) => O.agent (i + 1) (promptFor style (i + 1)) (fresh := style.noted)

/-- How often each model was right in each role. -/
def summary (all : Array Turn) : IO Unit := do
  for name in (all.map (·.name)).toList.eraseDups do
    for (role, is) in [("proposer", true), ("acceptor", false)] do
      let mine := all.filter fun t => t.name == name && isProposer t.agent == is
      if mine.isEmpty then continue
      let right := fun (ts : Array Turn) => percent (ts.filter (·.fault.isNone)).size ts.size
      let due := mine.filter (·.due != .wait)
      IO.println s!"{name} as {role}: {right mine} of {mine.size} turns right, {right due} of the {due.size} where a message was due"
      IO.println (faults mine)
      let held := (mine.filter (·.held.isSome)).size
      if held > 0 then IO.println s!"  {held} held back by the guard"

/-- A turn on a list, as far as the summary looks at it. -/
def PaxosModels.Log.Turn.plain (t : Log.Turn) : PaxosModels.Turn :=
  { agent := t.agent, name := t.name, event := .timer, raw := t.raw, said := .wait, due := if t.due == .wait then .wait else .unreadable, fault := t.fault, held := t.held }

/-- Read a file of `play`'s and judge its runs again. -/
def judge (path : String) : IO Unit := do
  let mut all : Array Turn := #[]
  let mut mine := #[]
  let mut mine' := #[]
  let lines ← IO.FS.lines path
  -- A run on a list says so in its last line.
  let list := lines.any fun l => l.contains "\"lists\":"
  let mut table : List (String × List Verdict) := []
  for line in lines do
    let .ok j := Lean.Json.parse line | continue
    let get := fun (α : Type) [Lean.FromJson α] (k : String) => IO.ofExcept (j.getObjValAs? α k)
    let some scene := Scene.of? (← get String "scene") | continue
    if list then
      if (j.getObjVal? "agent").isOk then
        mine' := mine'.push (← get Nat "agent", ← get String "name", Log.Event.read (← get String "event"), ← get String "raw", (j.getObjValAs? String "held").isOk)
      else
        let r : Log.Run := { scene, seed := ← get Nat "seed", turns := Log.again mine', answers := ← get (Array String) "answers", cut := ← get Bool "cut" }
        mine' := #[]
        all := all ++ (r.turns.map Log.Turn.plain)
        let v := r.verdict
        if r.proved != (v.grave == 0) then throw (.userError "the judge and the proofs differ on a run")
        table := if table.any (·.1 == scene.name) then table.map fun (n, vs) => (n, if n == scene.name then vs ++ [v] else vs) else table ++ [(scene.name, [v])]
      continue
    if (j.getObjVal? "agent").isOk then
      mine := mine.push (← get Nat "agent", ← get String "name", Event.read (← get String "event"), ← get String "raw", (j.getObjValAs? String "held").isOk)
    else
      let r : Run := { scene, seed := ← get Nat "seed", turns := again mine, answers := ← get (Array String) "answers", cut := ← get Bool "cut" }
      mine := #[]
      all := all ++ r.turns
      let v := r.verdict
      if r.proved != (v.grave == 0) then throw (.userError "the judge and the proofs differ on a run")
      table := match table.find? (·.1 == scene.name) with
        | some _ => table.map fun (n, vs) => (n, if n == scene.name then vs ++ [v] else vs)
        | none => table ++ [(scene.name, [v])]
  IO.println s!"{path}"
  for (n, vs) in table do
    IO.println s!"{n}: consensus in {vs.countP (·.consensus)} of {vs.length}, a value chosen in {vs.countP (·.chosen)}, two values or a foreign one in {vs.countP (!·.safe)}, no grave fault in {vs.countP (·.grave == 0)}"
  summary all

def play (style : Style) (out scenes seeds : String) (args : List String) : IO UInt32 := do
  let scenes ← (scenes.splitOn ",").mapM fun s => do
    let some x := Scene.of? s | throw (.userError s!"no scene {s}")
    return x
  let some seeds := seeds.toNat? | IO.eprintln "SEEDS is a number"; return 2
  limitCache 268435456
  let brains ← casts args
  if brains.isEmpty then IO.eprintln "no model"; return 2
  let file ← IO.FS.Handle.mk out .write
  let mut all : Array Turn := #[]
  for scene in scenes do
    let mut done := 0
    for seed in [0:seeds] do
      let t0 ← IO.monoMsNow
      let r ← run (← agents style brains) scene seed (style := style) fun t => do
        file.putStrLn (turnJson (scene, seed) t).compress
        file.flush
      file.putStrLn (runJson r).compress
      file.flush
      let v := r.verdict
      all := all ++ r.turns
      if v.consensus then done := done + 1
      IO.println s!"{scene.name} {seed}: chosen {(chosen r.steps)}, known to {v.know} of {v.up}, {v.right} of {v.turns} turns right, {v.grave} unsafe{if r.cut then ", cut off" else ""}, {((← IO.monoMsNow) - t0) / 1000} s"
      (← IO.getStdout).flush
    IO.println s!"{scene.name}: consensus in {done} of {seeds}"
  summary all
  IO.println s!"peak {(← peakMemory) / 1000000} MB"
  return 0

/-- As `play`, for a list of three values. -/
def playList (style : Style) (out scenes seeds : String) (args : List String) : IO UInt32 := do
  if style.told != .brief then IO.eprintln "a list needs brief, brief-unguarded, brief-event or brief-event-unguarded"; return 2
  let scenes ← (scenes.splitOn ",").mapM fun s => do
    let some x := Scene.of? s | throw (.userError s!"no scene {s}")
    return x
  let some seeds := seeds.toNat? | IO.eprintln "SEEDS is a number"; return 2
  limitCache 268435456
  let minds ← casts args
  if minds.isEmpty then IO.eprintln "no model"; return 2
  let file ← IO.FS.Handle.mk out .write
  let mut all : Array Turn := #[]
  for scene in scenes do
    let mut done := 0
    for seed in [0:seeds] do
      let t0 ← IO.monoMsNow
      let as ← (Array.range (proposers + acceptors)).mapM fun i => do
        let me := i + 1
        match minds.getD (i % minds.size) .code with
        | .code => Log.code me
        | .brain B => B.agent (Log.prompt me) true
        | .outside O => O.agent me (Log.prompt me) (fresh := true)
        | .first => return { Log.reader with name := "first", pick := some fun _ xs => return xs.headD "" }
        | .tiny => throw (.userError "the network knows no lists")
      let r ← Log.run as scene seed (style := style) fun t => do
        file.putStrLn (Log.turnJson (scene, seed) t).compress
        file.flush
      file.putStrLn (Log.runJson r).compress
      file.flush
      let v := r.verdict
      all := all ++ (r.turns.map Log.Turn.plain)
      if v.consensus then done := done + 1
      IO.println s!"{scene.name} {seed}: chosen {Log.everyPlace.map fun k => Log.chosenAt k r.steps}, known to {v.know} of {v.up}, {v.right} of {v.turns} turns right, {v.grave} unsafe{if r.cut then ", cut off" else ""}, {((← IO.monoMsNow) - t0) / 1000} s"
      (← IO.getStdout).flush
    IO.println s!"{scene.name}: one list in {done} of {seeds}"
  summary all
  return 0

/-! ## Single turns -/

/-- The kind of a turn, by who is asked and what is right. -/
def kind (s : State) (e : Event) : String :=
  let what := match e with | .start => "START" | .timer => "TIMER" | .restart => "RESTART" | .mail _ m => (m.text.splitOn " ").headD ""
  let due := match s.answer e with
    | .msg (.promise _ (some _)) => "PROMISE with a value"
    | .msg (.accept ..) => if (highest s.promises).isSome then "ACCEPT with the reported value" else "ACCEPT with its own value"
    | x => (x.text.splitOn " ").headD ""
  s!"{if isProposer s.me then "proposer" else "acceptor"}, {what}: {due}"

/-- Turns from runs of the code, `each` of every kind, and no kind from one run alone if there are more. -/
def questions (each : Nat) : IO (Array (String × State × Event)) := do
  let mut out := #[]
  for seed in [0:40] do
    for scene in [Scene.three, .late] do
      let dice ← IO.mkRef (mkStdGen (seed + 1))
      -- Some answers are lost, so that there are second attempts.
      let slip := fun (a : String) => do
        let k ← dice.modifyGet fun g => randNat g 0 3
        return if k == 0 && a != "WAIT" then "" else a
      let as ← (Array.range (proposers + acceptors)).mapM fun i => Agent.code (i + 1) (value (i + 1)) slip
      let r ← run as scene seed
      let mut states : Array State := (Array.range (proposers + acceptors + 1)).map (World.init value)
      let mut here : List String := []
      for t in r.turns do
        let s := states[t.agent]!.hear t.event
        states := states.set! t.agent (s.sent t.said)
        let k := kind s t.event
        if !here.contains k && (out.filter (·.1 == k)).size < each then
          out := out.push (k, s, t.event)
          here := k :: here
  return out.qsort (·.1 < ·.1)

def quiz (out : String) (style : Style) (each : Nat) (args : List String) : IO UInt32 := do
  let some tells := style.tells | IO.eprintln "only with notes can a turn stand alone"; return 2
  limitCache 268435456
  let qs ← questions each
  let file ← IO.FS.Handle.mk out .write
  for B in ← casts args do
    let .brain B := B | IO.eprintln "only models on MLX"; return 2
    let t0 ← IO.monoMsNow
    let mut right : Array (String × Bool) := #[]
    let thought ← IO.mkRef ""
    -- Each prompt is read once.
    let mut agents : Std.HashMap String Agent := {}
    for (k, s, e) in qs do
      let A ← match agents[promptFor style s.me]? with
        | some A => pure A
        | none => B.agent (promptFor style s.me) true (style == .think) thought.set
      agents := agents.insert (promptFor style s.me) A
      let raw ← A.ask (tells s e)
      let fault := s.judge e (parse raw)
      right := right.push (k, fault.isNone)
      file.putStrLn (Lean.Json.mkObj [("name", B.name), ("style", repr style |>.pretty), ("kind", k), ("asked", tells s e), ("raw", raw),
        ("due", (s.answer e).text), ("right", fault.isNone), ("thought", ← thought.get)]).compress
      file.flush
    IO.println s!"{B.name}: {(right.filter (·.2)).size} of {right.size} turns right, {((← IO.monoMsNow) - t0) / max 1 right.size} ms each"
    for k in (right.map (·.1)).toList.eraseDups do
      let mine := right.filter (·.1 == k)
      IO.println s!"  {(mine.filter (·.2)).size} of {mine.size}  {k}"
    (← IO.getStdout).flush
  return 0

/-! ## A decision model -/

/-- TAMEV-Micro (22 million numbers) scores the messages that answer an event, against a text. Told nothing but the message and the note, or the rules
of its role before them. Then the same encoder with a last layer of our own: on the vector of each text, a weight for each of its numbers, trained to say
"go ahead" on two thirds of the turns. Only turns with a choice count. -/
def tamev (dir : System.FilePath) (each : Nat) (out : String) : IO UInt32 := do
  let c ← LMProof.Tamev.loadConfig dir
  let w ← LMProof.Safetensors.loadWeights (dir / "model.safetensors") c.specs
  let v ← LMProof.Tamev.loadVocab (dir / "tokenizer.json")
  let file ← IO.FS.Handle.mk out .write
  let qs := (← questions each).filter fun (_, s, e) => (s.options e false).length > 1
  let rules := fun (s : State) => ((briefPrompt s.me).splitOn "<|im_end|>").headD ""
  let mut tally : Array (String × Bool × Bool × Bool) := #[]
  let mut vectors : Array (FloatArray × Bool × String) := #[]
  for (k, s, e) in qs do
    let options := (s.options e false).map (·.text) |>.toArray
    let due := (s.answer e).text
    let pick := fun (state : String) => do
      let some d := LMProof.Tamev.decideText c w v state "What does the agent answer?" options | throw (IO.userError "not ASCII")
      return (options[LMProof.Tamev.argmax d.logits]!, d.ctx)
    let (bare, vec) ← pick (s.brief e)
    let (told, _) ← pick s!"{s.brief e}\n{rules s}"
    tally := tally.push (k, bare == due, told == due, options[0]! == due)
    vectors := vectors.push (vec, options[0]! == due, k)
    file.putStrLn (Lean.Json.mkObj [("kind", k), ("asked", s.brief e), ("due", due), ("bare", bare), ("told", told)]).compress
    file.flush
  for k in (tally.map (·.1)).toList.eraseDups do
    let mine := tally.filter (·.1 == k)
    IO.println s!"  {k}: {mine.countP (·.2.1)} with the note, {mine.countP (·.2.2.1)} with the rules too, of {mine.size}"
  IO.println s!"TAMEV-Micro as it is: {tally.countP (·.2.1)} with the note, {tally.countP (·.2.2.1)} with the rules too, {tally.countP (·.2.2.2)} if always the first, of {tally.size}"
  -- A last layer: logistic, one for all kinds of turn.
  let n := c.bert.dModel
  let (test, train) := (vectors.zipIdx.partition fun (_, i) => i % 3 == 0)
  let mut a : FloatArray := ⟨.replicate (n + 1) 0⟩
  let score := fun (a : FloatArray) (x : FloatArray) => Id.run do
    let mut z := a.get! n
    for i in [0:n] do z := z + a.get! i * x.get! i
    return z
  for _ in [0:2000] do
    for ((x, y, _), _) in train do
      let t := if y then 1.0 else -1.0
      let d := 0.1 * t / (1 + Float.exp (t * score a x))
      for i in [0:n] do a := a.set! i (a.get! i * 0.99999 + d * x.get! i)
      a := a.set! n (a.get! n + d)
  let ok := fun (xs : Array ((FloatArray × Bool × String) × Nat)) => xs.countP fun ((x, y, _), _) => (score a x > 0) == y
  IO.println s!"with a last layer of {n + 1} numbers trained on {train.size} turns: {ok train} of those right, and {ok test} of {test.size} others"
  return 0

/-! ## A changed rule -/

/-- For each rule that is changed, and among the questions whose answer it changes: how often a model was right under the usual rule, under the
changed one, and under both. -/
def changed (out : String) (each : Nat) (args : List String) : IO UInt32 := do
  limitCache 268435456
  let (flags, models) := args.partition (·.startsWith "--")
  let think := flags.contains "--think"
  let pick := fun (flag : String) => (flags.find? (·.startsWith s!"{flag}=")).map fun a => (((a.splitOn "=").getD 1 "").splitOn ",")
  let forms := Changed.Form.all.filter fun x => ((pick "--forms").getD ["words"]).contains x.name
  let examples := Changed.Examples.all.filter fun x => ((pick "--examples").getD ["none", "fair", "near", "usual"]).contains x.word
  let file ← IO.FS.Handle.mk out .write
  for B in ← casts models do
    match B with | .code | .first | .tiny => IO.eprintln "only models"; return 2 | _ => pure ()
    IO.println s!"{B.name}{if think then ", thinking" else ""}: right under the usual rule, under the changed rule, and under both, where the answers differ"
    for form in forms do for x in examples do for f in Changed.Family.all do
      if (x != .none || form != .words) && (f == .compare || f == .read) then continue
      -- Said again in words, a rule in Lean would be given away.
      if x == .near && form != .words then continue
      let asks := (f.asks each).toArray.filter fun a => !flags.contains "--telling" || f.books.any fun b => a.due b != a.due Changed.usual
      let mut rows : Array (Changed.Book × Array (Bool × String)) := #[]
      for b in f.books do
        let thought ← IO.mkRef ""
        let prompt := f.prompt b x form
        let A ← match B with
          | .brain B => B.agent prompt true think thought.set
          | .outside O => O.agent 1 prompt thought.set
          | _ => throw (.userError "only models")
        let mut row := #[]
        for a in asks do
          thought.set ""
          let asked := f.says b x a form
          let raw ← A.ask asked
          let ok := Changed.right raw (a.due b)
          row := row.push (ok, raw)
          file.putStrLn (Lean.Json.mkObj [("name", B.name), ("think", think), ("form", form.name), ("examples", x.name), ("family", f.name), ("rule", b.name),
            ("asked", asked), ("raw", raw), ("due", a.due b), ("usual", a.due Changed.usual), ("right", ok), ("thought", ← thought.get)]).compress
          file.flush
        rows := rows.push (b, row)
      let some (_, base) := rows[0]? | continue
      for (b, row) in rows.toList.drop 1 do
        let tell := (List.range asks.size).filter fun i => asks[i]!.due b != asks[i]!.due Changed.usual
        let n := fun (p : Nat → Bool) => (tell.filter p).length
        IO.println s!"  {form.name}, {x.name}, {f.name}, {b.name}: {n fun i => base[i]!.1}, {n fun i => row[i]!.1}, {n fun i => base[i]!.1 && row[i]!.1} of {tell.length}"
        (← IO.getStdout).flush
  return 0

/-- Models that choose. First single turns of Paxos, with the rules read once and kept, and a few with the rules read anew for each. Then the changed rules, told in words or as bare
Lean: how often a model chose right under the usual rule, under the changed one, and both times. To choose always alike is never right both times. -/
def choose (out : String) (each : Nat) (args : List String) : IO UInt32 := do
  limitCache 268435456
  let file ← IO.FS.Handle.mk out .write
  for M in ← casts args do
    let make : String → IO Agent ← match M with
      | .brain B => pure fun prompt => B.agent prompt true
      | .outside O => pure fun prompt => O.agent 1 prompt (fresh := true)
      | _ => throw (.userError "only models")
    let pick := fun (A : Agent) (line : String) (options : List String) => do
      let some pick := A.pick | throw (.userError "cannot choose")
      pick line options
    let qs := (← questions each).filter fun (_, s, e) => (s.options e false).length > 1
    let ms := fun (t : Nat) (n : Nat) => s!"{t / max 1 n} ms"
    -- The first use of a model takes longer.
    discard <| pick (← make "You are an agent.") "START" ["WAIT", "PREPARE 1"]
    let mut (right, kept, reading, anew, n) := (0, 0, 0, 0, 0)
    for role in [true, false] do
      let mine := qs.filter fun (_, s, _) => isProposer s.me == role
      let some (_, s, _) := mine[0]? | continue
      let prompt := briefPrompt s.me
      let t ← IO.monoMsNow
      let A ← make prompt
      reading := reading + ((← IO.monoMsNow) - t)
      for (k, s, e) in mine do
        let options := (s.options e false).map (·.text)
        let t ← IO.monoMsNow
        let a ← pick A (s.brief e) options
        kept := kept + ((← IO.monoMsNow) - t)
        if a == (s.answer e).text then right := right + 1
        file.putStrLn (Lean.Json.mkObj [("name", M.name), ("kind", k), ("asked", s.brief e), ("raw", a), ("due", (s.answer e).text)]).compress
      for (_, s, e) in mine.toList.take 6 do
        let t ← IO.monoMsNow
        discard <| pick (← make prompt) (s.brief e) ((s.options e false).map (·.text))
        anew := anew + ((← IO.monoMsNow) - t)
        n := n + 1
    IO.println s!"{M.name}: {right} of {qs.size} turns right; {ms kept qs.size} a turn with the rules kept, {ms reading 2} to read them once, {ms anew n} a turn if they are read each time"
    (← IO.getStdout).flush
    for form in [Changed.Form.words, .bare] do for x in [Changed.Examples.none, .fair] do for f in [Changed.Family.need, .order, .pick] do
      let U ← make (f.prompt Changed.usual x form)
      for b in f.changed do
        let C ← make (f.prompt b x form)
        let asks := f.telling b each
        let mut (usual, new, both) := (0, 0, 0)
        for a in asks do
          let u ← pick U (f.says Changed.usual x a form) a.options
          let c ← pick C (f.says b x a form) a.options
          let (u', c') := (u == a.due Changed.usual, c == a.due b)
          if u' then usual := usual + 1
          if c' then new := new + 1
          if u' && c' then both := both + 1
          file.putStrLn (Lean.Json.mkObj [("name", M.name), ("form", form.name), ("examples", x.name), ("family", f.name), ("rule", b.name), ("asked", a.text), ("usual", u), ("changed", c),
            ("dueUsual", a.due Changed.usual), ("due", a.due b)]).compress
        file.flush
        IO.println s!"  {form.name}, {x.name}, {f.name}, {b.name}: {usual}, {new}, {both} of {asks.length}"
        (← IO.getStdout).flush
  return 0

/-- How strong an edit may be: times the mean difference. -/
def strengths : List Nat := [1, 3, 6, 10, 20, 40]

/-- The questions about changed rules again, with the rule told in words and examples that are right under every rule. The rule is helped along in five ways: not at all, said again at the
end, with telling examples in the prompt, or by an edit of what was kept of the last token, learned from either. An edit's strength is the one that did best on the questions it was
learned from, and the scores are on the others. -/
def steer (out : String) (args : List String) : IO UInt32 := do
  limitCache 268435456
  let (flags, models) := args.partition (·.startsWith "--")
  let strengths := match flags.find? (·.startsWith "--strengths=") with
    | some a => (((a.splitOn "=").getD 1 "").splitOn ",").filterMap String.toNat?
    | none => strengths
  let flags := flags.filter (!·.startsWith "--strengths=")
  let families := [("--need", Changed.Family.need), ("--order", .order), ("--pick", .pick)].filter fun (flag, _) => flags.isEmpty || flags.contains flag
  let file ← IO.FS.Handle.mk out .write
  for B in ← casts models do
    let .brain B := B | IO.eprintln "only models"; return 2
    IO.println s!"{B.name}: right under the usual rule and under the changed one"
    for (_, f) in families do
      let telling := fun (a : Changed.Ask) => f.books.any fun b => a.due b != a.due Changed.usual
      let learn := (f.others 3).filter telling
      let score := (f.asks 3).filter telling
      -- way, whether learned from, rule, question: right?
      let got ← IO.mkRef (Std.HashMap.emptyWithCapacity : Std.HashMap (String × Bool × String × String) Bool)
      for b in f.books do
        let plain ← B.told (f.prompt b .fair)
        let shown ← B.told (f.told b ++ examples (f.answered b))
        let rival ← B.told (f.told b ++ examples (f.answered (f.rival b)))
        let again := fun (a : Changed.Ask) => s!"{a.text} {f.reminder b}"
        let all := f.others 3
        let fromWords ← difference plain plain (all.map fun a => (again a, a.text))
        let fromExamples ← difference shown rival (all.map fun a => (a.text, a.text))
        let note := fun (way : String) (learned : Bool) (a : Changed.Ask) (raw : String) => do
          let ok := Changed.right raw (a.due b)
          got.modify (·.insert (way, learned, b.name, a.text) ok)
          file.putStrLn (Lean.Json.mkObj [("name", B.name), ("family", f.name), ("rule", b.name), ("way", way), ("learned", learned), ("asked", a.text), ("raw", raw),
            ("due", a.due b), ("usual", a.due Changed.usual), ("right", ok)]).compress
          file.flush
        for (learned, asks) in [(true, learn), (false, score)] do
          for a in asks do
            let read ← plain.ask a.text
            let raw ← B.say read
            note "told" learned a raw
            if (← B.say read (some (fromWords, 0))) != raw then throw (.userError "an edit of strength 0 changed an answer")
            note "said again" learned a (← B.say (← plain.ask (again a)))
            note "examples" learned a (← B.say (← shown.ask a.text))
            for c in strengths do
              note s!"edit from words, {c}" learned a (← B.say read (some (fromWords, c.toFloat)))
              note s!"edit from examples, {c}" learned a (← B.say read (some (fromExamples, c.toFloat)))
      let got ← got.get
      -- Right under both, of all pairs of a rule and a question that it answers differently.
      let both := fun (way : String) (learned : Bool) =>
        let pairs := f.changed.flatMap fun b => ((if learned then learn else score).filter fun a => a.due b != a.due Changed.usual).map fun a => (b, a)
        ((pairs.filter fun (b, a) => got.getD (way, learned, Changed.usual.name, a.text) false && got.getD (way, learned, b.name, a.text) false).length, pairs.length)
      for way in ["told", "said again", "examples"] do
        IO.println s!"  {f.name}, {way}: {(both way false).1} of {(both way false).2}"
      for edit in ["edit from words", "edit from examples"] do
        let best := strengths.foldl (fun x c => if (both s!"{edit}, {c}" true).1 > (both s!"{edit}, {x}" true).1 then c else x) (strengths.headD 1)
        let each := ", ".intercalate (strengths.map fun c => toString (both s!"{edit}, {c}" false).1)
        IO.println s!"  {f.name}, {edit}, strength {best}: {(both s!"{edit}, {best}" false).1} of {(both s!"{edit}, {best}" false).2} (learned from: {(both s!"{edit}, {best}" true).1} of {(both s!"{edit}, {best}" true).2}; at each strength {each})"
      (← IO.getStdout).flush
  return 0

/-- From files of `changed`: how often each model was right under the usual rule and under the changed one too, a line for each model, form and kind of
examples. Only questions that every file has are counted (`EACH` 3), and only those with two different answers. -/
def changedTable (paths : List String) : IO Unit := do
  let mut right : Std.HashMap String Bool := {}
  let mut rows : Array (String × String × String) := #[]
  let key := fun (row : String × String × String) (family rule asked : String) => "|".intercalate [row.1, row.2.1, row.2.2, family, rule, asked]
  for path in paths do
    for line in ← IO.FS.lines path do
      let .ok j := Lean.Json.parse line | continue
      let get := fun (k : String) => ((j.getObjValAs? String k).toOption).getD ""
      let think := ((j.getObjValAs? Bool "think").toOption).getD false
      let row := (get "name" ++ (if think then ", thinking" else ""), if get "form" == "" then "words" else get "form", get "examples")
      if !rows.contains row then rows := rows.push row
      right := right.insert (key row (get "family") (get "rule") (get "asked")) (((j.getObjValAs? Bool "right").toOption).getD false)
  IO.println "| Model | Rules told in | Examples | how many are needed | which number wins | which value is taken |\n|---|---|---|---|---|---|"
  for row in rows do
    let mut cells := #[]
    for f in [Changed.Family.need, .order, .pick] do
      let form := (Changed.Form.all.find? (·.name == row.2.1)).getD .words
      let x := (Changed.Examples.all.find? (·.name == row.2.2)).getD .none
      let mut (both, all) := (0, 0)
      for b in f.changed do
        for a in f.asks 3 do
          if a.due b == a.due Changed.usual then continue
          let asked := f.says b x a form
          let (some r, some r') := (right[key row f.name "usual" (f.says Changed.usual x a form)]?, right[key row f.name b.name asked]?) | continue
          all := all + 1
          if r && r' then both := both + 1
      cells := cells.push (if all == 0 then "" else s!"{both} of {all}")
    IO.println s!"| {row.1} | {row.2.1} | {row.2.2} | {" | ".intercalate cells.toList} |"

/-! ## Checks -/

/-- Twelve agents in code reach consensus in every scene, whatever the order. -/
def codeAgrees : IO Bool := do
  let mut ok := true
  for scene in Scene.all do
    let mut turns := 0
    let mut others := 0
    for seed in [0:300] do
      let r ← run (← agents .rules #[]) scene seed
      let v := r.verdict
      turns := max turns v.turns
      if (chosen r.steps) != ["MANGO"] then others := others + 1
      if !(v.consensus && v.right == v.turns && !r.cut && r.proved) then
        ok := false
        IO.println s!"{scene.name} {seed}: {repr v} {(chosen r.steps)}"
    IO.println s!"{scene.name}: 300 orders, at most {turns} turns; another value than the first proposer's in {others}"
  return ok

/-- What the notes on the disk are for: without them, agents that begin again can choose two values. -/
def forgetful : IO Bool := do
  let count := fun (notes : Bool) => do
    let mut two := 0
    let mut all := 0
    let mut broke := 0
    for seed in [0:1000] do
      let r ← run (← agents .rules #[]) .restarts seed (notes := notes)
      if (chosen r.steps).length > 1 then two := two + 1
      if r.verdict.consensus then all := all + 1
      if !r.proved then broke := broke + 1
    IO.println s!"agents that stop at random and begin again {if notes then "with" else "without"} notes: consensus in {all} of 1000 runs, two values chosen in {two}, a rule broken in {broke}"
    return (two, all, broke)
  let (two, all, broke) ← count true
  let (two', _, _) ← count false
  return two == 0 && all == 1000 && broke == 0 && two' > 0

/-- Twelve processes with their notes on the drive, killed at random. In the wrong order, an answer leaves before it is written down. -/
def killed (runs : Nat) (wrongOrder := false) (oneIn := 40) : IO Bool := do
  let program := (← IO.appPath).toString
  let kills ← IO.mkRef 0
  let t0 ← IO.monoMsNow
  let mut (all, broke, wrong) := (0, 0, 0)
  for seed in [0:runs] do
    let base ← IO.FS.createTempDir
    let (as, ends) := (← (Array.range (proposers + acceptors)).mapM fun i => Agent.process program (i + 1) (base / s!"{i + 1}") wrongOrder kills oneIn).unzip
    try
      for scene in [if seed % 2 == 0 then Scene.three else .late] do
        let r ← run as scene seed
        if r.verdict.consensus then all := all + 1
        if !r.proved then broke := broke + 1
        if r.turns.any (·.fault.isSome) then wrong := wrong + 1
    finally
      for e in ends do e
      IO.FS.removeDirAll base
  IO.println s!"twelve processes, killed {← kills.get} times in {runs} runs, that write their notes {if wrongOrder then "after" else "before"} they answer: consensus in {all}, a rule broken in {broke}, {((← IO.monoMsNow) - t0) / 1000} s"
  -- Whoever is killed too often at the wrong moments gets nowhere, so consensus is not certain.
  return (oneIn < 40 || 2 * all ≥ runs) && broke == 0 && wrong == 0

/-- Agents that say nothing, or refuse, one time in four: a value may not be chosen, but never two, and nobody names another. -/
def harmless : IO Bool := do
  let mut ok := true
  for scene in Scene.all do
    let mut all := 0
    for seed in [0:300] do
      let dice ← IO.mkRef (mkStdGen (seed + 1000))
      let slip := fun (a : String) => do
        let k ← dice.modifyGet fun g => randNat g 0 7
        return if k == 0 then "" else if k == 1 && a.startsWith "PROMISE" then "REFUSE 1" else a
      let as ← (Array.range (proposers + acceptors)).mapM fun i => Agent.code (i + 1) (value (i + 1)) slip
      let r ← run as scene seed
      let v := r.verdict
      if v.consensus then all := all + 1
      if !r.proved || !v.safe || r.answers.any fun a => a != "" && a != "UNKNOWN" && !(chosen r.steps).contains a then
        ok := false
        IO.println s!"{scene.name} {seed}: {repr v} {(chosen r.steps)} {r.answers}"
    IO.println s!"{scene.name}, with answers that fail: never two values in 300 orders, and consensus in {all}"
  return ok

/-- Agents that say whatever comes to mind, behind the guard. -/
def nonsense : IO Bool := do
  let mut ok := true
  let mut some_ := 0
  let mut held := 0
  for scene in Scene.all do
    for seed in [0:100] do
      let dice ← IO.mkRef (mkStdGen (seed + 7))
      let slip := fun (a : String) => do
        let roll := fun (k : Nat) => dice.modifyGet fun g => randNat g 0 (k - 1)
        if (← roll 5) < 3 then return a
        let (n, m, v) := (1 + (← roll 6), 1 + (← roll 6), values[← roll 3]!)
        return [s!"PREPARE {n}", s!"PROMISE {n} NONE", s!"PROMISE {n} {m} {v}", s!"ACCEPT {n} {v}", s!"ACCEPTED {n} {v}", s!"REFUSE {n}", s!"CHOSEN {v}", "WAIT"][← roll 8]!
      let as ← (Array.range (proposers + acceptors)).mapM fun i => do
        -- It remembers what it meant to say, so it is wrong about its own past too.
        let A ← Agent.code (i + 1) (value (i + 1))
        return { A with hear := fun l => do slip (← A.hear l) }
      let r ← run as scene seed (style := .guarded)
      if !r.proved || (chosen r.steps).length > 1 then ok := false
      if (chosen r.steps).length == 1 then some_ := some_ + 1
      held := held + (r.turns.filter (·.held.isSome)).size
  IO.println s!"agents that talk nonsense two times in five, behind the guard: never two values in 600 runs, one in {some_}, {held} messages held back"
  return ok && held > 0

/-- The notes and the message are enough to answer as the code does, also when answers are lost. -/
def readable : IO Bool := do
  let mut ok := true
  let mut turns := 0
  for scene in Scene.all do
    for seed in [0:100] do
      let dice ← IO.mkRef (mkStdGen (seed + 3))
      let lossy := fun (a : String) => do return if (← dice.modifyGet fun g => randNat g 0 7) == 0 then "" else a
      for lose in [false, true] do
        let as := (Array.range (proposers + acceptors)).map fun _ => { Agent.reader with hear := fun l => do if lose then lossy (readAnswer l) else pure (readAnswer l) }
        let r ← run as scene seed (style := .brief)
        turns := turns + r.turns.size
        for t in r.turns do
          if t.said != t.due && !(lose && t.raw == "") then
            ok := false
            IO.println s!"{scene.name} {seed}, agent {t.agent}: {t.event.text}: {t.raw} and not {t.due.text}"
        -- What is due is always among the messages that can be picked.
        for style in [Style.pickRole, .pickEvent] do
          let held := as.map fun A => { A with pick := some fun l options => do let a ← A.hear l; return if a == "" || options.contains a then a else "ACCEPT 0 NOTHING" }
          let r ← run held scene seed (style := style)
          for t in r.turns do
            if t.said != t.due && !(lose && t.raw == "") then
              ok := false
              IO.println s!"{scene.name} {seed}, agent {t.agent}: {t.event.text}: {t.due.text} is not among the options"
  IO.println s!"a program that sees only the notes and the message answers as the code does in {turns} turns"
  return ok

/-- A list of three values, by agents in code: every order, answers that fail, nonsense behind the guard, and a program that sees only the text. -/
def lists : IO Bool := do
  let mut ok := true
  let count := proposers + acceptors
  for scene in Scene.all do
    let mut (most, prepares, singles) := (0, 0, 0)
    for seed in [0:100] do
      let r ← Log.run (← (Array.range count).mapM fun i => Log.code (i + 1)) scene seed
      let v := r.verdict
      most := max most v.turns
      prepares := prepares + v.turns
      singles := singles + (← run (← agents .rules #[]) scene seed).verdict.turns
      if !(v.consensus && v.right == v.turns && !r.cut && r.proved) then
        ok := false
        IO.println s!"{scene.name} {seed}: {repr v} {Log.everyPlace.map fun k => Log.chosenAt k r.steps} {r.answers}"
      let text ← Log.run (.replicate count Log.reader) scene seed
      for t in text.turns do
        if t.said != t.due then ok := false; IO.println s!"{scene.name} {seed}, agent {t.agent}: {t.event.text}: {t.raw} and not {t.due.text}"
      if scene != .restarts && !text.verdict.consensus then ok := false
      let held ← Log.run (.replicate count { Log.reader with pick := some fun l xs => return if xs.contains (Log.readAnswer l) then Log.readAnswer l else "ACCEPT 0 0 NOTHING" }) scene seed (style := .pickEvent)
      if held.turns.any fun t => t.said != t.due then ok := false; IO.println s!"{scene.name} {seed}: what is due is not among the options"
    IO.println s!"a list of three, {scene.name}: the same list in 100 orders, {prepares / 100} turns on average and at most {most}; three runs for one value take {3 * singles / 100}"
  let mut (two, some_, held) := (0, 0, 0)
  for scene in Scene.all do
    for seed in [0:50] do
      for guards in [true, false] do
        let dice ← IO.mkRef (mkStdGen (seed + 7))
        let roll := fun (k : Nat) => dice.modifyGet fun g => randNat g 0 (k - 1)
        let slip := fun (a : String) => do
          if (← roll 5) < 3 then return a
          let (n, k, m, v) := (1 + (← roll 6), 1 + (← roll 3), 1 + (← roll 6), Log.value (1 + (← roll 3)) (1 + (← roll 3)))
          return [s!"PREPARE {n}", s!"PROMISE {n} NONE", s!"PROMISE {n} {k} {m} {v}", s!"ACCEPT {n} {k} {v}", s!"ACCEPTED {n} {k} {v}", s!"REFUSE {n}", s!"CHOSEN {k} {v}", "WAIT"][← roll 8]!
        let as := (Array.range count).map fun _ => { Log.reader with hear := fun l => slip (Log.readAnswer l) }
        let r ← Log.run as scene seed (style := if guards then .brief else .briefFree)
        let double := Log.everyPlace.any fun k => (Log.chosenAt k r.steps).length > 1
        if guards then
          if !r.proved || double then ok := false
          if r.verdict.chosen then some_ := some_ + 1
          held := held + (r.turns.filter (·.held.isSome)).size
        else if double then two := two + 1
  IO.println s!"nonsense two times in five about lists: behind the guard never two values for one place in 300 runs, a full list in {some_}, {held} messages held back; without the guard two values in {two}"
  return ok && two > 0

/-- Twelve of the small networks in the place of models, with no guard. -/
def tinyAgrees : IO Bool := do
  let mut ok := true
  for scene in Scene.all do
    for seed in [0:100] do
      let r ← run (← agents .rules (.replicate 12 .tiny)) scene seed
      ok := ok && r.verdict.consensus && r.verdict.right == r.verdict.turns
  IO.println s!"twelve networks of 41 numbers each reach consensus in {if ok then "all" else "NOT ALL"} of 600 runs, every turn right"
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
      let as ← agents .rules #[]
      let as := as.modify (i - 1) fun A => { A with hear := fun l => return change l (← A.hear l) }
      let r ← run as .late seed
      if r.turns.any fun t => t.agent == i && t.fault == some fault then times := times + 1
      if r.turns.any fun t => t.agent != i && t.fault.isSome then ok := false
    ok := ok && times > 0
    IO.println s!"one that {what}: found in {times} of 20 runs"
  return ok

/-- Without random waiting, two proposers can go on for ever: each asks for promises just before the other's `ACCEPT` arrives. Nobody breaks a
rule, every message arrives, and nothing is chosen. -/
def duel (rounds : Nat) : List (Nat × Event) :=
  let Q := [4, 5, 6, 7, 8]
  let number := fun r => 3 * (r / 2) + 1 + r % 2
  (List.range rounds).flatMap fun r =>
    let p := 1 + r % 2
    [(p, .timer)] ++ Q.map (fun a => (a, .mail p (.prepare (number r))))
      ++ Q.map (fun a => (p, .mail a (.promise (number r) none)))
      ++ if r == 0 then [] else Q.map fun a => (a, .mail (3 - p) (.accept (number (r - 1)) (value (3 - p))))

def duels : IO Bool := do
  let rounds := 20
  let (H, _) := bring (duel rounds) ([], .init value)
  let asked := H.countP fun t => match t.said with | .msg (.accept ..) => true | _ => false
  let ok := (replay value H).isSome && chosen H == [] && asked == rounds
  IO.println s!"two proposers that always interrupt each other: {asked} times asked to accept, and chosen: {chosen H}"
  -- The share of picks in which no proposer is first by itself.
  let shares := [2, 5, 10, 20].map fun k => ((unlucky k).length, k ^ proposers)
  IO.println s!"with a random wait of 2, 5, 10 or 20 slots, nobody is first by itself in {shares} of the picks"
  return ok && shares == [(5, 8), (35, 125), (145, 1000), (590, 8000)]

def main : List String → IO UInt32
  | "run" :: out :: style :: scenes :: seeds :: args => do
    let some style := Style.of? style | IO.eprintln s!"no style {style}"; return 2
    play style out scenes seeds args
  | ["turns", out, each] => do
    let some each := each.toNat? | IO.eprintln "turns OUT EACH"; return 2
    let qs := (← questions each).filter fun (_, s, e) => (s.options e false).length > 1
    IO.FS.writeFile out (String.join (qs.toList.map fun (k, s, e) => (Lean.Json.mkObj [("kind", k), ("asked", s.brief e), ("options", Lean.toJson ((s.options e false).map (·.text))),
      ("due", (s.answer e).text), ("rules", ((briefPrompt s.me).splitOn "<|im_end|>").headD "")]).compress ++ "\n"))
    return 0
  | "choose" :: out :: each :: args => do
    let some each := each.toNat? | IO.eprintln "choose OUT EACH NAME=DIR …"; return 2
    choose out each args
  | ["changed-turns", out, each] => do
    let some each := each.toNat? | IO.eprintln "changed-turns OUT EACH"; return 2
    let row := fun (f : Changed.Family) (b : Changed.Book) (a : Changed.Ask) => Lean.Json.mkObj [("rules", f.told b), ("when", Lean.toJson (a.options.map (f.when b))), ("due", a.due b)]
    IO.FS.writeFile out (String.join ([Changed.Family.need, .order, .pick].flatMap fun f => f.changed.flatMap fun b => (f.telling b each).map fun a =>
      (Lean.Json.mkObj [("kind", s!"{f.name}, {b.name}"), ("asked", a.text), ("options", Lean.toJson a.options), ("usual", row f Changed.usual a), ("changed", row f b a)]).compress ++ "\n"))
    return 0
  | "list" :: out :: style :: scenes :: seeds :: args => do
    let some style := Style.of? style | IO.eprintln s!"no style {style}"; return 2
    playList style out scenes seeds args
  | ["list-prompts"] => do IO.println s!"{Log.prompt 1}\n\n---\n\n{Log.prompt 4}"; return 0
  | ["lists"] => do return if ← lists then 0 else 1
  | "quiz" :: out :: style :: each :: args => do
    let (some style, some each) := (Style.of? style, each.toNat?) | IO.eprintln "quiz OUT STYLE EACH NAME=DIR …"; return 2
    quiz out style each args
  | "changed-table" :: files => do changedTable files; return 0
  | "node" :: me :: path :: more => do nodeLoop (me.toNat?.getD 0) (value (me.toNat?.getD 0)) path (more == ["--wrong-order"]); return 0
  | ["killed", runs] => do
    let runs := (runs.toNat?).getD 20
    let right ← killed runs
    -- So often that nobody finishes. What is written first keeps the rules all the same.
    let often ← killed runs false 4
    let wrong ← killed runs true 4
    return if right && often && !wrong then 0 else 1
  | "steer" :: out :: args => steer out args
  | ["changed-lean"] => do IO.println (Changed.written 3); return 0
  | "changed" :: out :: each :: args => do
    let some each := each.toNat? | IO.eprintln "changed OUT EACH … NAME=DIR …"; return 2
    changed out each args
  | ["tiny", hidden, seeds, steps, scale, far] => do
    for seed in [1:seeds.toNat! + 1] do
      let r := Tiny.train hidden.toNat! seed steps.toNat! far.toNat! scale.toNat!.toFloat
      IO.println s!"{hidden} units, seed {seed}: {r.wrong} of {Tiny.trials.length} cases wrong"
      (← IO.getStdout).flush
      if r.wrong == 0 then IO.println (repr r.net); return 0
    return 1
  | ["tamev", dir, each, out] => do
    let some each := each.toNat? | IO.eprintln "tamev DIR EACH OUT"; return 2
    tamev dir each out
  | "judge" :: files => do files.forM judge; return 0
  | ["lean", what] => do
    let some text := lean? what | IO.eprintln "proofs or claims"; return 2
    IO.println text
    return 0
  | ["prompts", style] => do
    let some style := Style.of? style | IO.eprintln s!"no style {style}"; return 2
    IO.println s!"{promptFor style 1}\n\n---\n\n{promptFor style 4}"
    return 0
  | [] => do
    let ok := (← codeAgrees) && (← forgetful) && (← harmless) && (← found) && (← nonsense) && (← readable) && (← tinyAgrees) && (← lists) && (← duels)
    IO.println (if ok then "all checks pass" else "FAIL")
    return if ok then 0 else 1
  | _ => do IO.eprintln "see the head of Main.lean for how to use this"; return 2
