import LMProofKv
import LMProof.Check
import LMProof.Hf
import LMProof.HfTokenizer

/-!
`lake exe lmproof-kv-serve [option=value …]`: a long prompt arrives while other texts are
being written, on one core, with SmolLM2-135M.

`streams` texts are written side by side, one token each per pass of the model. After
`before` passes a prompt of `tokens` tokens arrives. The server reads it by one of these
plans, then writes `after` more passes with the new text among the others:

| Plan | What happens |
|---|---|
| `whole` | the prompt is read in one go, and the others wait |
| `between:N` | `N` tokens of the prompt, a pass for the others, the next `N`, … |
| `together:N` | each pass takes `N` tokens of the prompt and the others' next tokens |
| `split:N:R` | another process reads the prompt, `N` tokens in a pass, and sends its keys and values at `R` MB/s while it goes on reading; the new text joins the others once all have arrived |

`N = 0` is the whole prompt, and `R = 0` a link with no limit. The other process is this
program again (`--prefill`), on another core of the same machine: its first token and the
word that it is ready come over standard error, the cache over standard output, `piece`
rows at a time. Each piece starts when the one before has left.

Every plan must write the same tokens, and end the prompt with the same logits bit for
bit. The program fails if one does not.

| Option | Meaning | Default |
|---|---|---|
| `plans` | separated by commas | `whole,between:512,between:128,between:32,together:512,together:128,together:32` |
| `tokens` | length of the prompt | 4000 |
| `streams` | texts already being written | 3 |
| `before`, `after` | passes before the prompt arrives and after it is read | 10 |
| `under` | start the other process with this command, such as `taskset -c 2,3` to give it a core of its own | |
| `times` | write when each token came out to this file | |

`lmproof-kv-serve --rates` times passes by their number of tokens, and the same
arithmetic with weights in the cache and in memory. `lmproof-kv-serve --same N` reads `N`
tokens both ways: with `forward` in uneven pieces, and one at a time with lmproof-kv's
one-token kernels.
-/

open LMProof LMProof.Model LMProof.Check LMProofKv LMProofKv.Batch

inductive Plan where
  | between (n : Nat)
  | together (n : Nat)
  /-- Read by another process, over a link of so many MB/s. -/
  | split (n rate : Nat)

def Plan.parse (s : String) : Option Plan :=
  match s.splitOn ":" with
  | ["whole"] => some (.between 0)
  | ["between", n] => n.toNat?.map .between
  | ["together", n] => n.toNat?.map .together
  | ["split", n, r] => return .split (← n.toNat?) (← r.toNat?)
  | _ => none

def ms (ns : Nat) : Float := ns.toFloat / 1e6

/-- One decimal. -/
def tenth (x : Float) : String :=
  let r := (x * 10).round.toUInt64.toNat
  s!"{r / 10}.{r % 10}"

def median (a : Array Nat) : Nat := (a.qsort (· < ·))[a.size / 2]?.getD 0

def gaps (a : Array Nat) : Array Nat := (a.zip (a.extract 1 a.size)).map fun (s, t) => t - s

/-- What a run did. Times are in nanoseconds from its start. -/
structure Run where
  arrived : Nat
  /-- When each pass that wrote for the streams ended. -/
  wrote : Array Nat
  /-- When the prompt's first token was out. -/
  first : Nat
  /-- When it had its second, from which on it is one of the streams. -/
  second : Nat
  /-- The tokens of each text, the new one last. -/
  out : Array (Array Nat)
  /-- The logits after the prompt. -/
  logits : FloatArray

/-- A pass, timed as it runs: `lazyPure` keeps the compiler from moving it. -/
def pass (c : Config) (m : Batch.Weights) (caches : Array Cache) (parts : Array Part) :
    IO (Array FloatArray × Array Cache) := IO.lazyPure fun _ => forward c m caches parts

/-- The last token of each text in `out`, to be read next. -/
def nexts (out : Array (Array Nat)) (n : Nat) : Array Part :=
  (Array.range n).map fun t => { text := t, tokens := #[out[t]!.back!] }

def write (out : Array (Array Nat)) (ls : Array FloatArray) (n : Nat) : Array (Array Nat) :=
  (Array.range n).foldl (fun out t => out.modify t (·.push (Decode.argmax ls[t]!))) out

/-- `caches` and `out` are the streams after their own prompts; each has one token out. -/
def serve (c : Config) (m : Batch.Weights) (caches : Array Cache) (out : Array (Array Nat)) (prompt : Array Nat)
    (before after : Nat) (plan : Plan) : IO Run := do
  let n := out.size
  let t0 ← IO.monoNanosNow
  let mut caches := caches.push (Cache.empty c)
  let mut out := out
  let mut wrote := #[]
  for _ in [0:before] do
    let (ls, cs) ← pass c m caches (nexts out n)
    caches := cs; out := write out ls n
    wrote := wrote.push ((← IO.monoNanosNow) - t0)
  let arrived := (← IO.monoNanosNow) - t0
  let mut fed := 0
  let mut logits := FloatArray.empty
  let mut first := 0
  while fed < prompt.size do
    let size := match plan with | .between k => if k == 0 then prompt.size else k | .together k => max k 1 | .split .. => 0
    let upto := min prompt.size (fed + size)
    let piece : Part := { text := n, tokens := prompt.extract fed upto, logits := upto == prompt.size }
    fed := upto
    match plan with
    | .split .. => throw (IO.userError "not for one process")
    | .between _ =>
      let (ls, cs) ← pass c m caches #[piece]
      caches := cs; logits := ls[0]!
      if fed == prompt.size then first := (← IO.monoNanosNow) - t0
      -- After the last piece the new text joins the pass below.
      if fed < prompt.size then
        let (ls, cs) ← pass c m caches (nexts out n)
        caches := cs; out := write out ls n
        wrote := wrote.push ((← IO.monoNanosNow) - t0)
    | .together _ =>
      let (ls, cs) ← pass c m caches ((nexts out n).push piece)
      caches := cs; logits := ls[n]!; out := write out ls n
      let now := (← IO.monoNanosNow) - t0
      wrote := wrote.push now
      if fed == prompt.size then first := now
  out := out.push #[Decode.argmax logits]
  for _ in [0:after] do
    let (ls, cs) ← pass c m caches (nexts out (n + 1))
    caches := cs; out := write out ls (n + 1)
    wrote := wrote.push ((← IO.monoNanosNow) - t0)
  return { arrived, wrote, first, second := wrote[wrote.size - after]!, out, logits }

/-! ## Two processes -/

/-- Rows in a message. -/
def piece : Nat := 128

def readExactly (h : IO.FS.Handle) (n : Nat) : IO ByteArray := do
  let mut out := ByteArray.emptyWithCapacity n
  while out.size < n do
    let bs ← h.read (min (n - out.size) 1048576).toUSize
    if bs.isEmpty then throw (IO.userError "the other process closed the link")
    out := out ++ bs
  return out

/-- Send `bytes` no faster than `rate` MB/s, starting when the link is free. Returns when
it is free again. -/
def send (h : IO.FS.Stream) (rate : Nat) (free : Nat) (bytes : ByteArray) : IO Nat := do
  let start := max free (← IO.monoNanosNow)
  let slice := 262144
  for i in [0:(bytes.size + slice - 1) / slice] do
    let upto := min bytes.size ((i + 1) * slice)
    if rate > 0 then
      let due := start + upto * 1000 / rate
      let now ← IO.monoNanosNow
      if now < due then IO.sleep ((due - now) / 1000000).toUInt32
    h.write (bytes.extract (i * slice) upto)
  h.flush
  return ← if rate > 0 then pure (start + bytes.size * 1000 / rate) else IO.monoNanosNow

/-- The process that reads the prompt. It waits for a line, reads, says its first token
at once, and sends the cache and then the logits. -/
def prefillSide (c : Config) (m : Batch.Weights) (prompt : Array Nat) (size rate : Nat) : IO Unit := do
  let out ← IO.getStdout
  let err ← IO.getStderr
  err.putStrLn "ready"; err.flush
  if (← (← IO.getStdin).getLine).isEmpty then return
  let size := if size == 0 then prompt.size else size
  let mut caches := #[Batch.Cache.empty c]
  let mut link : Task (Except IO.Error Nat) := .pure (.ok 0)
  let mut fed := 0
  let mut logits := FloatArray.empty
  while fed < prompt.size do
    let upto := min prompt.size (fed + size)
    let (ls, cs) ← pass c m caches #[{ text := 0, tokens := prompt.extract fed upto, logits := upto == prompt.size }]
    caches := cs; logits := ls[0]!
    if upto == prompt.size then
      err.putStrLn s!"{Decode.argmax logits}"; err.flush
    while fed < upto do
      let rows := min piece (upto - fed)
      let bytes := Handoff.encode c caches[0]! fed rows
      link ← IO.mapTask (prio := .dedicated) (fun free => do send out rate (← IO.ofExcept free) bytes) link
      fed := fed + rows
  let _ ← IO.ofExcept (← IO.wait link)
  let _ ← send out 0 0 (Disk.pushFloats .empty logits c.vocab)

/-- The process that writes. Two threads listen to the other one, so that no stream waits
for the link; only putting the rows into the cache happens between passes. -/
def serveSplit (c : Config) (m : Batch.Weights) (caches : Array Cache) (out : Array (Array Nat)) (tokens : Nat)
    (before after size rate : Nat) (under : List String) : IO Run := do
  let n := out.size
  let command := under ++ [(← IO.appPath).toString, "--prefill", toString tokens, toString size, toString rate]
  let child ← IO.Process.spawn {
    cmd := command.head!, args := command.tail.toArray
    stdin := .piped, stdout := .piped, stderr := .piped }
  let said ← child.stderr.getLine
  if said != "ready\n" then throw (IO.userError s!"the other process said {said}")
  let t0 ← IO.monoNanosNow
  let mut caches := caches.push (Cache.empty c)
  let mut out := out
  let mut wrote := #[]
  for _ in [0:before] do
    let (ls, cs) ← pass c m caches (nexts out n)
    caches := cs; out := write out ls n
    wrote := wrote.push ((← IO.monoNanosNow) - t0)
  let arrived := (← IO.monoNanosNow) - t0
  child.stdin.putStrLn "go"; child.stdin.flush
  let firstTok ← IO.asTask (prio := .dedicated) do
    let l ← child.stderr.getLine
    let some t := l.trimAscii.toString.toNat? | throw (IO.userError s!"the other process said {l}")
    return (t, (← IO.monoNanosNow) - t0)
  let queue : IO.Ref (Array (Nat × ByteArray)) ← IO.mkRef #[]
  let listen ← IO.asTask (prio := .dedicated) do
    let mut got := 0
    while got < tokens do
      -- A pass of the other process is cut into pieces of its own.
      let ends := if size == 0 then tokens else min tokens ((got / size + 1) * size)
      let rows := min piece (ends - got)
      let bytes ← readExactly child.stdout (rows * Handoff.rowBytes c)
      queue.modify (·.push (rows, bytes))
      got := got + rows
    let logits ← readExactly child.stdout (c.vocab * 8)
    return Disk.readFloats logits 0 c.vocab
  while caches[n]!.len < tokens do
    let (ls, cs) ← pass c m caches (nexts out n)
    caches := cs; out := write out ls n
    wrote := wrote.push ((← IO.monoNanosNow) - t0)
    for (rows, bytes) in ← queue.modifyGet fun q => (q, #[]) do
      caches ← IO.lazyPure fun _ => caches.modify n fun s => Handoff.join c s rows bytes
    -- A broken link would leave this loop waiting.
    if ← IO.hasFinished listen then
      if let .error e := listen.get then throw e
  let (t, first) ← IO.ofExcept (← IO.wait firstTok)
  out := out.push #[t]
  for _ in [0:after] do
    let (ls, cs) ← pass c m caches (nexts out (n + 1))
    caches := cs; out := write out ls (n + 1)
    wrote := wrote.push ((← IO.monoNanosNow) - t0)
  let logits ← IO.ofExcept (← IO.wait listen)
  let code ← child.wait
  if code != 0 then throw (IO.userError s!"the other process ended with {code}")
  return { arrived, wrote, first, second := wrote[wrote.size - after]!, out, logits }

/-- One text's tokens agree as far as both go. -/
def agree (a b : Array Nat) : Bool := (a.zip b).all fun (x, y) => x == y

def rates (c : Config) (m : Batch.Weights) (ids : Array Nat) : IO Unit := do
  IO.println "| Tokens in the pass | ms a pass | ms a token |\n|---|---|---|"
  for n in [1, 2, 3, 4, 6, 12, 24, 48, 96, 192] do
    let mut ts := #[]
    for r in [0:if n < 48 then 9 else 3] do
      let part : Part := { text := 0, tokens := ids.extract r (r + n) }
      let t0 ← IO.monoNanosNow
      let (ls, _) ← pass c m #[Cache.empty c] #[part]
      if ls[0]!.size != c.vocab then throw (IO.userError "no logits")
      ts := ts.push ((← IO.monoNanosNow) - t0)
    let t := ms (median ts)
    IO.println s!"| {n} | {tenth t} | {tenth (t / n.toFloat)} |"
    (← IO.getStdout).flush
  -- One row against the output head, and against as many weights from a piece that fits the cache.
  let d := c.dModel
  let small := 48
  let head := m.packed[c.index .head]!
  let near := Batch.cut head 0 (small * d)
  let x := Batch.cut m.embed 0 (6 * d)
  for rows in [1, 6] do
    let mut far := #[]
    let mut close := #[]
    for _ in [0:9] do
      let t0 ← IO.monoNanosNow
      let y ← IO.lazyPure fun _ => matPacked rows c.vocab d x head
      let t1 ← IO.monoNanosNow
      let mut s := 0.0
      for _ in [0:c.vocab / small] do
        let z ← IO.lazyPure fun _ => matPacked rows small d x near
        s := s + z[0]!
      let t2 ← IO.monoNanosNow
      if s + y[0]! == 0.123 then IO.println ""
      far := far.push (t1 - t0); close := close.push (t2 - t1)
    let gb := (8 * c.vocab * d).toFloat / 1e9
    IO.println s!"{rows} row(s) times {c.vocab * d / 1000000} million weights: {tenth (ms (median far))} ms from memory ({tenth (gb / (ms (median far) / 1000))} GB/s), {tenth (ms (median close))} ms from the cache"

def main (args : List String) : IO UInt32 := do
  let opt (k : String) : Option String := args.findSome? fun o => match o.splitOn "=" with
    | [a, v] => if a == k then some v else none
    | _ => none
  let num (k : String) (d : Nat) : Nat := (opt k >>= String.toNat?).getD d
  let root := "../lmproof/.lake/smollm2"
  let c ← Hf.loadConfig s!"{root}/config.json"
  let tok ← HfTokenizer.load s!"{root}/tokenizer.json"
  let read (name : String) : IO (Array Nat) := do
    let some ids := tok.encode (← IO.FS.readFile s!"../lmproof/test/corpus/{name}.md")
      | throw (IO.userError "text does not encode")
    return ids.toArray
  let long := (← read "lean-stack-why") ++ (← read "madhava-read-the-verse")
  let ps ← Hf.loadWeights c s!"{root}/model.safetensors"
  if let "--same" :: n :: _ := args then
    let ids := long.extract 0 (n.toNat?.getD 200)
    let m := Batch.Weights.of c ps
    let p := Policy.perLayer c 32 16
    let ((want, _), _) := Id.run ((prefill c p (memStore Id) Choice.all.picker ps ids).run (Mem.empty p.streams))
    let mut caches := #[Batch.Cache.empty c]
    let mut at' := 0
    let mut same := true
    let mut pieces := 0
    for size in (List.range ids.size).map (fun i => [1, 7, 64, 3, 129][i % 5]!) do
      if at' < ids.size then
        let upto := min ids.size (at' + size)
        let (ls, cs) := forward c m caches #[{ text := 0, tokens := ids.extract at' upto }]
        caches := cs; at' := upto; pieces := pieces + 1
        same := same && sameArr ls[0]! want[upto - 1]!
    IO.println s!"{ids.size} tokens in {pieces} pieces: the logits after each piece equal those of one token at a time bit for bit: {same}"
    return if same then 0 else 1
  let m ← IO.lazyPure fun _ => Batch.Weights.of c ps
  if let ["--prefill", tokens, size, rate] := args then
    let some [tokens, size, rate] := [tokens, size, rate].mapM String.toNat? | throw (IO.userError "not numbers")
    prefillSide c m (long.extract 0 tokens) size rate; return 0
  if args.head? == some "--rates" then rates c m long; return 0
  let (tokens, streams, before, after) := (num "tokens" 4000, num "streams" 3, num "before" 10, num "after" 10)
  let prompt := long.extract 0 tokens
  if prompt.size < tokens then throw (IO.userError s!"the text has only {long.size} tokens")
  -- The streams continue stretches of 40 tokens from the end of the text.
  let starts := (Array.range streams).map fun i =>
    let from' := long.size - 200 * (i + 1)
    ({ text := i, tokens := long.extract from' (from' + 40) } : Part)
  let (ls, caches) ← pass c m (Array.replicate streams (Cache.empty c)) starts
  let out := write (Array.replicate streams #[]) ls streams
  let under := ((opt "under").getD "").splitOn " " |>.filter (· != "")
  let names := ((opt "plans").getD "whole,between:512,between:128,between:32,together:512,together:128,together:32").splitOn ","
  IO.println s!"{streams} streams; a prompt of {tokens} tokens arrives after {before} passes. Times in ms."
  IO.println "| Plan | First token | Second token | Between tokens, before | While reading, median | Longest wait | Tokens each stream got before that | Between tokens, after |"
  IO.println "|---|---|---|---|---|---|---|---|"
  let mut reference : Option Run := none
  let mut same := true
  let mut lines := "plan,event,ms\n"
  for name in names do
    let some plan := Plan.parse name | throw (IO.userError s!"no plan {name}")
    let r ← match plan with
      | .split size rate => serveSplit c m caches out tokens before after size rate under
      | _ => serve c m caches out prompt before after plan
    let old := gaps (r.wrote.filter (· ≤ r.arrived))
    -- The waits that overlap the reading: up to the first pass after it.
    let during := gaps (r.wrote.extract (before - 1) (r.wrote.size - after + 1))
    let new := gaps (r.wrote.extract (r.wrote.size - after) r.wrote.size)
    let met := (r.wrote.filter fun t => r.arrived < t && t < r.second).size
    IO.println s!"| {name} | {tenth (ms (r.first - r.arrived))} | {tenth (ms (r.second - r.arrived))} | {tenth (ms (median old))} | {tenth (ms (median during))} | {tenth (ms (during.foldl max 0))} | {met} | {tenth (ms (median new))} |"
    (← IO.getStdout).flush
    lines := lines ++ s!"{name},arrived,{tenth (ms r.arrived)}\n{name},first,{tenth (ms r.first)}\n{name},second,{tenth (ms r.second)}\n"
    for t in r.wrote do lines := lines ++ s!"{name},wrote,{tenth (ms t)}\n"
    match reference with
    | none => reference := some r
    | some q =>
      if !(sameArr q.logits r.logits && (q.out.zip r.out).all fun (a, b) => agree a b) then
        same := false
        IO.println s!"{name} wrote something else"
  if let some file := opt "times" then IO.FS.writeFile file lines
  IO.println s!"every plan wrote the same tokens, and the same logits after the prompt bit for bit: {same}"
  return if same then 0 else 1
