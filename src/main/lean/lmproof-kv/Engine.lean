import LMProofKv
import LMProof.Check
import LMProof.Hf
import LMProof.HfTokenizer

/-!
`lake exe lmproof-kv-engine [option=value …]`: several requests at once in one bounded memory,
with SmolLM2-135M on one core (`LMProofKv.Paged`, `Ele.Batching`).

`docs` texts are each asked `questions` questions: a request is a text, then a question of its own.
They come in turns, one about each text, and all are there from the start. Every way of running them
must write the tokens that each request gets alone from a decoder that reads one token at a time;
the program fails if one does not.

| Option | Meaning | Default |
|---|---|---|
| `docs`, `questions` | how many texts, and questions about each | 2, 4 |
| `shared` | tokens in a text | 400 |
| `limit` | tokens written for a request | 16 |
| `slots` | how many requests may run at once | 4 |
| `chunk` | how many tokens of prompts a pass reads | 128 |
| `rows` | tokens in a block | 16 |
| `blocks` | sizes of the memory to try, separated by commas | `256,64` |
| `rules` | how to look for known beginnings: `off`, `blocks`, `tree` | all |
| `orders` | who joins next: `arrival`, `longest` | `arrival` |
| `check` | `no` leaves out the reference, which takes longer than the rest | `yes` |

It needs `../lmproof/scripts/fetch-smollm2.sh`.
-/

open LMProof LMProof.Model LMProof.Check LMProofKv LMProofKv.Batch Ele.Batching

/-- `d` decimals. -/
def dec (d : Nat) (x : Float) : String :=
  let r := (x * (10 ^ d).toFloat).round.toUInt64.toNat
  if d == 0 then toString r else
  let frac := toString (r % 10 ^ d)
  s!"{r / 10 ^ d}.{"".pushn '0' (d - frac.length)}{frac}"

def questions : List String := [
  "\n\nQuestion: What is this text about?\nAnswer:", "\n\nIn one sentence, the main point is that",
  "\n\nThe three most important words above are", "\n\nQuestion: Who should read this, and why?\nAnswer:",
  "\n\nA good title for this text would be", "\n\nThe author would probably disagree with",
  "\n\nQuestion: What is left out?\nAnswer:", "\n\nTo summarize, the text says"]

/-- One pass. The state is given away, so its memory is written in place. -/
def pass (cfg : Ele.Batching.Config Nat FloatArray) (M : Model Nat FloatArray Paged.Store)
    (st : State Nat FloatArray Paged.Store) : IO (State Nat FloatArray Paged.Store) :=
  IO.lazyPure fun _ => step cfg M st

def main (args : List String) : IO UInt32 := do
  let opt (k d : String) : String := (args.findSome? fun o => match o.splitOn "=" with
    | [a, v] => if a == k then some v else none
    | _ => none).getD d
  let num (k : String) (d : Nat) : Nat := ((opt k "").toNat?).getD d
  let root := "../lmproof/.lake/smollm2"
  let c ← Hf.loadConfig s!"{root}/config.json"
  let tok ← HfTokenizer.load s!"{root}/tokenizer.json"
  let encode (text : String) : IO (Array Nat) := do
    let some ids := tok.encode text | throw (IO.userError "text does not encode")
    return ids.toArray
  let corpus := (← encode (← IO.FS.readFile "../lmproof/test/corpus/lean-stack-why.md")) ++
    (← encode (← IO.FS.readFile "../lmproof/test/corpus/madhava-read-the-verse.md"))
  let ps ← Hf.loadWeights c s!"{root}/model.safetensors"
  let m ← IO.lazyPure fun _ => Batch.Weights.of c ps
  let (docs, each, shared, limit) := (num "docs" 2, num "questions" 4, num "shared" 400, num "limit" 16)
  let (slots, chunk, rows) := (num "slots" 4, num "chunk" 128, num "rows" 16)
  if rows == 0 || rows % 8 != 0 then throw (IO.userError "rows must be a multiple of 8")
  if corpus.size < docs * shared then throw (IO.userError s!"the texts have only {corpus.size} tokens")
  if each > questions.length then throw (IO.userError s!"there are only {questions.length} questions")
  let text (d : Nat) := corpus.extract (d * (corpus.size / docs)) (d * (corpus.size / docs) + shared)
  let tails ← (questions.take each).mapM encode
  let asks : Array Paged.Ask := (tails.flatMap fun q => (List.range docs).map fun d => { prompt := text d ++ q, limit }).toArray
  -- Each alone, one token at a time. What comes before the question is read once, and each has a thread.
  let mut want : Array (Array Nat) := #[]
  if opt "check" "yes" == "yes" then
    let p := Policy.perLayer c 32 16
    let S := memStore (A := FloatArray) Id
    let t0 ← IO.monoMsNow
    let read ← (Array.range docs).mapM fun d => IO.asTask <| IO.lazyPure fun _ =>
      Id.run ((prefill c p S Choice.all.picker ps (text d)).run (Mem.empty p.streams))
    let read ← read.mapM fun t => do IO.ofExcept (← IO.wait t)
    let outs ← (Array.range asks.size).mapM fun i => do
      let some ((_, st), mem) := read[i % docs]? | throw (IO.userError "no text")
      IO.asTask <| IO.lazyPure fun _ => Id.run do
        let ((ls, st'), mem') := (feed c p S Choice.all.picker ps st tails[i / docs]!.toList).run mem
        let mut l := ls.back!
        let mut st := st'
        let mut mem := mem'
        let mut out := #[]
        for _ in [0:limit] do
          let x := Decode.argmax l
          out := out.push x
          let ((l', st'), mem') := (LMProofKv.step c p S Choice.all.picker ps st x).run mem
          l := l'; st := st'; mem := mem'
        return out
    want ← outs.mapM fun t => do IO.ofExcept (← IO.wait t)
    IO.println s!"{asks.size} requests alone, one token at a time, on several cores: {dec 1 (((← IO.monoMsNow) - t0).toFloat / 1000)} s"
  IO.println s!"{docs} texts of {shared} tokens with {each} questions each; {limit} tokens written for each. {slots} run at once, {chunk} tokens of prompts in a pass, blocks of {rows}."
  IO.println "| Blocks | Lookup | Order | Passes | Tokens read | Found | Paused | Copied | Given up | Seconds | First token, mean s | Tokens written per s |"
  IO.println "|---|---|---|---|---|---|---|---|---|---|---|---|"
  let mut same := true
  for blocks in ((opt "blocks" "256,64").splitOn ",").map String.toNat! do
    for (rname, rule) in [("off", Ele.Prefix.Rule.off), ("blocks", .blocks), ("tree", .tree)] do
      if !((opt "rules" "off,blocks,tree").splitOn ",").contains rname then continue
      for (oname, order) in [("arrival", Order.arrival), ("longest", .longestKnown)] do
        if !((opt "orders" "arrival").splitOn ",").contains oname then continue
        let cfg : Ele.Batching.Config Nat FloatArray := { rows, blocks, slots, chunk, rule, order }
        let M := Paged.model c m rows
        let mut st := Paged.start c cfg
        for a in asks do
          match submit cfg st a.request with
          | .ok st' => st := st'
          | .error e => throw (IO.userError e)
        let mut first : Array (Option Nat) := asks.map fun _ => none
        let t0 ← IO.monoNanosNow
        while !(st.running.isEmpty && st.waiting.isEmpty) do
          st ← pass cfg M st
          let now := (← IO.monoNanosNow) - t0
          for s in st.running ++ st.done do
            if s.out.size > 0 && first[s.id]!.isNone then first := first.set! s.id (some now)
        let secs := ((← IO.monoNanosNow) - t0).toFloat / 1e9
        let mean := (first.foldl (fun (n : Nat) (t : Option Nat) => n + t.getD 0) 0).toFloat / 1e9 / asks.size.toFloat
        let wrote := st.done.foldl (fun n s => n + s.out.size) 0
        if st.done.length != asks.size then same := false
        for s in st.done do
          if let some w := want[s.id]? then if s.out != w then same := false
        IO.println s!"| {blocks} | {rname} | {oname} | {st.stats.passes} | {st.stats.read} | {st.stats.found} | {st.stats.paused} | {st.pool.stats.copied} | {st.pool.stats.dropped} | {dec 1 secs} | {dec 1 mean} | {dec 1 (wrote.toFloat / secs)} |"
        (← IO.getStdout).flush
  if want.isEmpty then
    IO.println "not checked against each request alone"
    return 0
  IO.println s!"\nevery request got the tokens it gets alone, every time: {same}"
  return if same then 0 else 1
