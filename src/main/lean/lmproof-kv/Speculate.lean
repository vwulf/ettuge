import LMProofKv.SpeculativeSampling
import LMProof.Check
import LMProof.Hf
import LMProof.HfTokenizer

/-!
`lake exe lmproof-kv-speculate [option=value …]`: SmolLM2-360M writes, with and without
guesses, on one core. The guesses come from SmolLM2-135M, or are copied from the text
(`lookup`). Every way must write the same tokens; the program fails if one does not.

With a `temperature` the tokens are drawn at random, so each way writes a text of its own. That
all of them have the same probabilities is proved, not checked here.

| Option | Meaning | Default |
|---|---|---|
| `tokens` | how many tokens to write after each prompt | 64 |
| `k` | numbers of guesses to try, separated by commas | `2,4,6` |
| `prompts` | which prompts, of `story`, `code`, `edit` | all |
| `temperature`, `topk`, `topp` | draw the tokens, as in `LMProof.Decode.Sampling` | 0, 0, 1 |
| `seeds` | with a temperature: how many texts to write each way | 1 |
| `reference` | also compare this many tokens with `LMProof.Decode.generate`, which is slow | 0 |

It needs `../lmproof/scripts/fetch-smollm2.sh` and `../lmproof/scripts/fetch-smollm2-360m.sh`.
-/

open LMProof LMProof.Model LMProof.Check LMProofKv LMProofKv.Batch
open LMProof.Speculative (Drafter drafted lookup write)

def prompts : List (String × String) := [
  ("story", "Once upon a time, in a small village by the sea, there lived an old fisherman who had never learned to swim. One morning"),
  ("code", "def fibonacci(n):\n    \"\"\"Return the n-th Fibonacci number.\"\"\"\n    if n < 2:\n        return n\n    a, b = 0, 1\n    for _ in range(n - 1):\n        a, b = b, a + b\n    return b\n\n\ndef factorial(n):\n    \"\"\"Return n factorial.\"\"\"\n"),
  ("edit", "The list of cities, one per line:\nParis is the capital of France.\nRome is the capital of Italy.\nMadrid is the capital of Spain.\nLisbon is the capital of Portugal.\nVienna is the capital of Austria.\n\nThe same list again:\nParis is the capital of France.\nRome is")]

def ms (ns : Nat) : Float := ns.toFloat / 1e6

/-- `d` decimals. -/
def dec (d : Nat) (x : Float) : String :=
  let r := (x * (10 ^ d).toFloat).round.toUInt64.toNat
  if d == 0 then toString r else
  let frac := toString (r % 10 ^ d)
  s!"{r / 10 ^ d}.{"".pushn '0' (d - frac.length)}{frac}"

def median (a : Array Nat) : Nat := (a.qsort (· < ·))[a.size / 2]?.getD 0

def timed {α : Type} (f : Unit → α) : IO (α × Nat) := do
  let t0 ← IO.monoNanosNow
  let a ← IO.lazyPure f
  return (a, (← IO.monoNanosNow) - t0)

/-- The time of a pass over `n` tokens after the prompt. -/
def passTime (c : Config) (m : Batch.Weights) (prompt : Array Nat) (n : Nat) : IO Nat := do
  let M := onePass c m
  let mut s := M.add (Cache.empty c) prompt
  let mut ts := #[]
  for i in [0:9] do
    let toks := (Array.range n).map fun j => prompt[(i + j) % prompt.size]!
    let s' := s
    s := Cache.empty c
    let ((_, s'), t) ← timed fun _ => M.read s' toks
    s := M.keep s' prompt.size
    ts := ts.push t
  return median ts

/-- Tokens drawn at random: several texts for every prompt and way of guessing. -/
def sampled (c c' : Config) (m m' : Batch.Weights) (encode : String → IO (Array Nat)) (names : List String) (ks : List Nat)
    (n seeds : Nat) (s : Decode.Sampling) : IO Unit := do
  let M := onePass c m
  let M' := onePass c' m'
  let w := SpeculativeSampling.weights s
  IO.println s!"temperature {s.temperature}, top-k {s.topK}, top-p {s.topP}: {seeds} texts of {n} tokens each way"
  IO.println "| Text | Guesses from | At most | Passes of the large model | Guesses kept | ms a token | Speedup |\n|---|---|---|---|---|---|---|"
  for (name, text) in prompts do
    if !names.contains name then continue
    let ids ← encode text
    let (_, t0) ← timed fun _ => M.add (Cache.empty c) ids.pop
    let (_, t0') ← timed fun _ => M'.add (Cache.empty c') ids.pop
    let run {δ : Type} (D : SpeculativeSampling.Drafter δ) (d : Array Nat → δ) (k read : Nat) : IO (Nat × Nat × Nat × Float) := do
      let mut passes := 0
      let mut guessed := 0
      let mut kept := 0
      let mut time := 0
      for seed in [0:seeds] do
        let (((_, log), _), t) ← timed fun _ =>
          (SpeculativeSampling.write M w D (Cache.empty c) d k ids n).run ⟨(seed * 7919 + k).toUInt64⟩
        passes := passes + log.size
        for (a, b) in log do
          guessed := guessed + a
          kept := kept + b
        time := time + (t - read)
      return (passes, guessed, kept, ms time / (n * seeds).toFloat)
    let nothing : SpeculativeSampling.Drafter Unit := { next := fun _ _ => (none, ()), settle := fun _ _ _ _ => () }
    let (_, _, _, plain) ← run nothing (fun _ => ()) 0 t0
    IO.println s!"| {name} | nothing | 0 | {n * seeds} | | {dec 0 plain} | 1.00 |"
    for k in ks do
      let row (who : String) (r : Nat × Nat × Nat × Float) : IO Unit := do
        let (passes, guessed, kept, each) := r
        IO.println s!"| {name} | {who} | {k} | {passes} | {kept} of {guessed} | {dec 0 each} | {dec 2 (plain / each)} |"
        (← IO.getStdout).flush
      row "SmolLM2-135M" (← run (SpeculativeSampling.drafted M' w) (M'.add (Cache.empty c')) k (t0 + t0'))
      row "lookup" (← run (SpeculativeSampling.certain k (lookup 2)) (fun _ => (none, ())) k t0)

/-- A decimal number. -/
def toFloat (s : String) : Float := match s.splitOn "." with
  | [a] => a.toNat!.toFloat
  | [a, b] => (a ++ b).toNat!.toFloat / (10 ^ b.length).toFloat
  | _ => 0

def main (args : List String) : IO UInt32 := do
  let opt (k d : String) : String := (args.findSome? fun o => match o.splitOn "=" with
    | [a, v] => if a == k then some v else none
    | _ => none).getD d
  let n := (opt "tokens" "64").toNat!
  let ks := ((opt "k" "2,4,6").splitOn ",").map String.toNat!
  let names := (opt "prompts" "story,code,edit").splitOn ","
  let reference := (opt "reference" "0").toNat!
  let tok ← HfTokenizer.load "../lmproof/.lake/smollm2/tokenizer.json"
  let load (dir : String) : IO (Config × Params) := do
    let c ← Hf.loadConfig s!"../lmproof/.lake/{dir}/config.json"
    return (c, ← Hf.loadWeights c s!"../lmproof/.lake/{dir}/model.safetensors")
  let (c, ps) ← load "smollm2-360m"
  let m ← IO.lazyPure fun _ => Batch.Weights.of c ps
  let mut same := true
  if reference > 0 then
    let some ids := tok.encode prompts.head!.2 | throw (IO.userError "text does not encode")
    let want := LMProof.Decode.generate c ps ids.toArray reference
    let got := (write (onePass c m) Decode.argmax (lookup 2) (Cache.empty c) (fun _ => ()) 4 ids.toArray reference).1
    same := got == want
    IO.println s!"{reference} tokens equal LMProof.Decode.generate's: {same}"
  let (c', ps') ← load "smollm2"
  let m' ← IO.lazyPure fun _ => Batch.Weights.of c' ps'
  let heat := toFloat (opt "temperature" "0")
  if heat > 0 then
    let encode (text : String) : IO (Array Nat) := do
      let some ids := tok.encode text | throw (IO.userError "text does not encode")
      return ids.toArray
    sampled c c' m m' encode names ks n (opt "seeds" "1").toNat!
      { temperature := heat, topK := (opt "topk" "0").toNat!, topP := toFloat (opt "topp" "1") }
    return if same then 0 else 1
  let M := onePass c m
  let M' := onePass c' m'
  for (name, text) in prompts do
    if !names.contains name then continue
    let some ids := tok.encode text | throw (IO.userError "text does not encode")
    let ids := ids.toArray
    -- No guesses: a round is one token, read alone.
    let none' : Drafter Unit := { guess := fun _ _ _ => ([], ()), settle := fun _ _ _ _ => () }
    let run {δ : Type} (D : Drafter δ) (d : Array Nat → δ) (k n : Nat) :=
      timed fun _ => write M Decode.argmax D (Cache.empty c) d k ids n
    -- The time to read the prompt, taken off below.
    let (_, t0) ← timed fun _ => M.add (Cache.empty c) ids.pop
    let (_, t0') ← timed fun _ => M'.add (Cache.empty c') ids.pop
    let ((want, _), t) ← run none' (fun _ => ()) 0 n
    let plain := ms (t - t0) / n.toFloat
    let one ← passTime c m ids 1
    let one' ← passTime c' m' ids 1
    IO.println s!"\n{name}: a prompt of {ids.size} tokens, then {n} more. A pass over one token takes {dec 0 (ms one)} ms, the drafting model's {dec 0 (ms one')} ms."
    IO.println "| Guesses from | At most | Passes of the large model | Guesses right | ms a token | Speedup | Checking pass, ms |\n|---|---|---|---|---|---|---|"
    IO.println s!"| nothing | 0 | {n} | | {dec 0 plain} | 1.00 | |"
    for k in ks do
      let check ← passTime c m ids (k + 1)
      for (who, r) in [("SmolLM2-135M", run (drafted M' Decode.argmax) (M'.add (Cache.empty c')) k n), ("lookup", run (lookup 2) (fun _ => ()) k n)] do
        let ((got, log), t) ← r
        let read := if who == "lookup" then t0 else t0 + t0'
        let each := ms (t - read) / n.toFloat
        let (guessed, right) := log.foldl (fun (a, b) (g, r) => (a + g, b + r)) (0, 0)
        if got != want then same := false
        IO.println s!"| {who} | {k} | {log.size} | {right} of {guessed} | {dec 0 each} | {dec 2 (plain / each)} | {dec 0 (ms check)} |"
        (← IO.getStdout).flush
    IO.println s!"It wrote: {((String.fromUTF8? ⟨(tok.decode want.toList).toArray⟩).getD "?").replace "\n" "⏎"}"
  IO.println s!"\nevery way wrote the same tokens: {same}"
  return if same then 0 else 1
