import ServeSim

/-!
`lake exe servesim check`: the simulator against what is known.

1. **Every request is served**: each gets exactly its tokens, in every plan and kind of
   traffic, and no server sets more memory aside than it has.
2. **Queueing theory**: with one machine, prompts of one length and answers of one token,
   the mean wait is that of an M/D/1 queue, `ρD / 2(1 - ρ)`.
3. **SmolLM2-135M on a CPU**: a long prompt among three streams, against the times that
   `lmproof-kv-serve` measured. The machine's two speeds come from its `--rates` table, and
   the cost of attending from the plan that reads the prompt whole. The other plans are
   predictions.
4. **A published study of 32 A100s**, which chunks and splits a 70B model under load in
   another simulator: its prompt speed, and which of the two keeps which promise.

`lake exe servesim sweep [machines=4] [link=50] [extra=3] [seconds=300] [seed=11] [kinds=…]`: for every kind
of traffic and plan, the most requests a second at which nine in ten keep each promise.
`link` is in GB/s, `extra` in ms a pass, `seconds` how long requests keep coming.
-/

open ServeSim

/-- One decimal. -/
def tenth (x : Float) : String :=
  let r := (x.abs * 10).round.toUInt64.toNat
  s!"{if x < 0 && r > 0 then "-" else ""}{r / 10}.{r % 10}"

def hundredth (x : Float) : String :=
  let r := (x * 100).round.toUInt64.toNat
  s!"{r / 100}.{(toString (100 + r % 100)).drop 1}"

def kinds : List Kind := [
  { name := "documents", prompt := 8000, answer := 230 },
  { name := "coding agent, nothing in store", prompt := 22000, answer := 400 },
  { name := "coding agent, 95% in store", prompt := 22000, stored := 0.95, answer := 400 },
  { name := "chat", prompt := 1400, answer := 300 },
  { name := "reasoning", prompt := 1000, answer := 4000 }]

/-! ## Checks -/

def served : IO Bool := do
  let mut ok := true
  let mut runs := 0
  for k in kinds do
    for plan in [Plan.mixed 4 512, .mixed 4 100000, .split 1 3, .split 3 1, .split 2 2 512] do
      for (rate, batch) in [(1.0, 256), (40.0, 256), (40.0, 3)] do
        let rs := requests k rate 7 60
        let s : Setup := { model := llama70B, machine := h100x8, plan, batch }
        let w := simulate s rs
        runs := runs + 1
        let all := ((w.outcomes rs).zip rs).all fun (o, r) => o.got == r.answer && r.at' < o.first && o.first ≤ o.last
        let empty := w.servers.all fun v => v.held == 0 && v.waiting.isEmpty && v.reading.isEmpty && v.writing.isEmpty
        -- A text too large for a machine is let in alone.
        let fits := w.servers.all fun v => v.peak ≤ s.room
        if !(all && empty && fits) then
          ok := false; IO.println s!"FAIL: {k.name}, {plan.name}, {rate}, {batch}: tokens {all}, empty {empty}, memory {fits}"
  IO.println s!"{runs} runs: every request got exactly its tokens, every server ended empty and within its memory: {ok}"
  return ok

def queueing : IO Bool := do
  let mut ok := true
  let s : Setup := { model := llama70B, machine := h100x8, plan := .mixed 1 2000 }
  let d := passTime s.model s.machine { reads := #[(0, 2000)] }
  let count := 10000
  for load in [0.3, 0.6, 0.8] do
    let rate := load / d.toFloat * 1e6
    let tasks := (Array.range 16).map fun seed => Task.spawn fun _ => Id.run do
      let rs := (requests { name := "", prompt := 2000, answer := 1, spread := 0 } rate seed.toUInt64 count).map
        ({ · with answer := 1 })
      -- By hand: one after another, each as soon as it has come and the one before is done.
      let mut free := 0
      let mut same := true
      let mut wait := 0
      for (r, o) in rs.zip ((simulate s rs).outcomes rs) do
        free := max free r.at' + d
        same := same && o.first == free
        wait := wait + (o.first - o.arrived - d)
      return (same, wait.toFloat / count.toFloat)
    let runs := tasks.map Task.get
    let mean := runs.foldl (fun a r => a + r.2) 0 / runs.size.toFloat
    let want := load * d.toFloat / (2 * (1 - load))
    let same := runs.all (·.1)
    IO.println s!"one machine {load.toString.take 3} busy: mean wait {tenth (mean / 1000)} ms, by M/D/1 {tenth (want / 1000)} ms; every start as worked out by hand: {same}"
    if !same || (mean / want - 1).abs > 0.05 then ok := false
  return ok

/-- What `lmproof-kv-serve` measured in one session: seconds to the first token, seconds
from there to the second, and the longest wait of a stream. -/
structure Seen where
  name : String
  plan : Plan
  first : Float
  second : Float
  longest : Float

/-- `lmproof-kv-serve --rates`, before and after: ms for a pass of 1 and of 192 tokens. -/
def rates : Float × Float := (65.9, 1520.1)

def seen : List Seen := [
  ⟨"whole prompt", .mixed 1 4000, 75.8, 0.3, 76.1⟩,
  ⟨"512 in each pass", .mixed 1 512, 72.8, 0.2, 12.8⟩,
  ⟨"128 in each pass", .mixed 1 128, 76.5, 0.2, 3.69⟩,
  ⟨"32 in each pass", .mixed 1 32, 101.1, 0.2, 1.58⟩,
  ⟨"another process, 512, 10 MB/s", .split 1 1 512, 77.8, 4.1, 0.20⟩]

def cpu : IO Bool := do
  -- Three measurements for three unknowns: the weights, a token, and attending.
  let (one, many) := rates
  let token := (many - one) / 191 / 1000
  let compute := smol.flops / token
  let bandwidth := smol.weights / (one / 1000 - token)
  let whole := 75.8
  let model := { smol with attend := (whole - one / 1000 - 3999 * token) / (4000 * 4001 / 2) * compute }
  let machine : Machine := { compute, bandwidth, overlap := false, memory := 16e9 }
  IO.println s!"SmolLM2 on one core: {tenth (bandwidth / 1e9)} GB/s, {tenth (compute / 1e9)} GFLOPS"
  IO.println "| Plan | First token (s) | simulated | To the second (s) | simulated | Longest wait (s) | simulated |"
  IO.println "|---|---|---|---|---|---|---|"
  let mut ok := true
  for m in seen do
    let streams := (Array.range 3).map fun _ => ({ at' := 0, prompt := 40, stored := 39, answer := 3000 } : Request)
    let long : Request := { at' := 3000000, prompt := 4000, answer := 11 }
    let rs := streams.push long
    let w := simulate { model, machine, plan := m.plan, link := 10e6 } rs
    let o := (w.outcomes rs)[3]!
    -- The longest gap that the new text sees is the one before its second token.
    let second := o.gap.toFloat / 1e6
    let longest := ((w.outcomes rs).extract 0 3).foldl (fun a o => max a (o.gap.toFloat / 1e6)) 0
    IO.println s!"| {m.name} | {tenth m.first} | {tenth o.wait} | {tenth m.second} | {tenth second} | {hundredth m.longest} | {hundredth longest} |"
    if (o.wait / m.first - 1).abs > 0.2 || (longest / m.longest - 1).abs > 0.35 then ok := false
  return ok

/-- [TaiChi](https://arxiv.org/abs/2508.01989), Table 2: Llama-2-70B on 32 A100s, four to
a machine, 12 requests a second, prompts under 4,096 tokens, chunks of 1,024. The table is
the share of requests that kept each promise. The paper gives neither the mean lengths nor
the split behind it. 200 tokens out and 6:2 (one that it tries) are assumed, and 2,300 tokens
in is chosen because it fits the row of chunks. At 6:2 that is about what six machines can
read, so the queue grows for as long as requests come and the split's shares depend on how
many come: 600 and 3,000 are shown. -/
def taichi : IO Bool := do
  let read := passTime llama70B a100x4 { reads := #[(0, 1024)] }
  let speed := 1024 / (read.toFloat / 1e6)
  IO.println s!"four A100s, 70B: {tenth (speed / 1000)} thousand prompt tokens a second (published: about 5)"
  let run := fun plan n =>
    let rs := (requests { name := "", prompt := 2300, answer := 200, spread := 0.4 } 12 5 n).map
      fun r => { r with prompt := min r.prompt 4095 }
    (simulate { model := llama70B, machine := a100x4, plan, link := 25e9 } rs).outcomes rs
  let runs := [run (.mixed 8 1024) 600, run (.mixed 8 1024) 3000, run (.split 6 2) 600, run (.split 6 2) 3000]
  IO.println "| First token, each after | Chunks, published | simulated | Split, published | simulated |\n|---|---|---|---|---|"
  let mut ok := speed > 3500 && speed < 6500
  for (f, e, a, b) in [(16.0, 60.0, 7, 98), (5.0, 250.0, 97, 42), (6.0, 100.0, 16, 50)] do
    match runs.map fun o => 100 * kept ⟨f, e⟩ o with
    | [c, c', s, s'] =>
      IO.println s!"| {tenth f} s, {tenth e} ms | {a}% | {tenth c}%, {tenth c'}% | {b}% | {tenth s}%, {tenth s'}% |"
      if f == 16.0 then ok := ok && s > c + 40 && s' > c' + 40
      if f == 5.0 then ok := ok && c > s + 20 && c' > s' + 20
    | _ => ok := false
  return ok

def check : IO UInt32 := do
  let mut ok := true
  for c in [served, queueing, cpu, taichi] do ok := (← c) && ok
  IO.println (if ok then "all checks pass" else "FAILED")
  return if ok then 0 else 1

/-! ## The sweep -/

/-- Seconds to the first token, and milliseconds a token after it. -/
def promises : List Promise :=
  [0.5, 1, 2, 5, 10].flatMap fun f => [15, 20, 30, 50, 100, 200].map fun e => ⟨f, e⟩

def plans (machines : Nat) : List Plan :=
  [256, 512, 1024, 2048, 4096].map (.mixed machines ·) ++
    ((List.range (machines - 1)).map fun p => .split (p + 1) (machines - 1 - p))

/-- The rate at which the arithmetic alone keeps every machine busy. -/
def most (s : Setup) (k : Kind) : Float :=
  let (p, a) := (k.prompt.toFloat, k.answer.toFloat)
  let old := p * k.stored
  let work := (p - old + a) * s.model.flops + s.model.attend * ((p * p - old * old) / 2 + a * (p + a / 2))
  s.plan.machines.toFloat * s.machine.compute / work

/-- Where `kept` falls through nine in ten, between two of the tried rates. -/
def limit (tried : Array (Float × Float)) : Float := Id.run do
  let mut last : Option (Float × Float) := none
  for (rate, share) in tried do
    if share < 0.9 then
      return match last with
        | none => 0
        | some (r, s) => r + (rate - r) * (s - 0.9) / (s - share)
    last := some (rate, share)
  return (last.map (·.1)).getD 0

def sweep (machines seconds seed : Nat) (link extra : Float) (only : String) (file : String) : IO UInt32 := do
  let mut lines := "kind,plan,first,each,rate\n"
  for k in kinds.filter fun k => k.name.startsWith only do
    -- Long enough for queues to grow if they are going to, however long the answers are.
    let time := max seconds.toFloat (k.answer.toFloat * 0.15)
    let base : Setup := { model := llama70B, machine := { h100x8 with extra := extra / 1000 }, plan := .mixed machines 512, link := link * 1e9 }
    let top := most base k
    let tasks := (plans machines).map fun plan => Task.spawn fun _ => Id.run do
      let mut tried := #[]
      let mut share := 0.05
      while share < 1.3 do
        let rs := requests k (top * share) seed.toUInt64 (max 300 (top * share * time).toUInt64.toNat)
        let w := simulate { base with plan } rs
        let ks := promises.map fun p => kept p (w.outcomes rs) (1 / 3)
        tried := tried.push (top * share, ks)
        if ks.all (· < 0.8) && share > 0.1 then break
        share := share * 1.2
      return (plan, promises.zipIdx.map fun (_, i) => limit (tried.map fun (r, ks) => (r, ks[i]!)))
    let found := tasks.map Task.get
    IO.println s!"\n{k.name}: {k.prompt} tokens in, {(k.stored * 100).round.toUInt64}% of them in store, {k.answer} out; {tenth top} requests a second is what the arithmetic allows"
    IO.println s!"| First token, then a token every | {" | ".intercalate (found.map (·.1.name))} |"
    IO.println s!"|---|{"".intercalate (found.map fun _ => "---|")}"
    for (p, i) in promises.zipIdx do
      IO.println s!"| {tenth p.first} s, {tenth p.each} ms | {" | ".intercalate (found.map fun (_, ls) => hundredth ls[i]!)} |"
      for (plan, ls) in found do
        lines := lines ++ s!"\"{k.name}\",{plan.name},{tenth p.first},{tenth p.each},{hundredth ls[i]!}\n"
    (← IO.getStdout).flush
  if file != "" then IO.FS.writeFile file lines
  return 0

def main (args : List String) : IO UInt32 := do
  let opt (k : String) (d : String) : String := (args.findSome? fun o => if o.startsWith (k ++ "=") then some (o.drop (k.length + 1)).toString else none).getD d
  let num (k : String) (d : Nat) : Nat := ((opt k "").toNat?).getD d
  match args.head? with
  | some "check" => check
  | some "sweep" => sweep (num "machines" 4) (num "seconds" 300) (num "seed" 11) (num "link" 50).toFloat (num "extra" 3).toFloat (opt "kinds" "") (opt "csv" "")
  | _ => IO.println "servesim check | servesim sweep [machines=4] [link=50] [extra=3] [seconds=300] [seed=11] [kinds=PREFIX] [csv=FILE]"; return 1
