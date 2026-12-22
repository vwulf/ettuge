import Lean.Data.Json
import LMProof.Decode
import LMProof.HfTokenizer

/-!
# Evals: multiple-choice log-likelihoods and bits per byte (Roadmap 6, pipeline step 4)

The two measurements most language-model benchmarks reduce to, computed as
EleutherAI's lm-evaluation-harness computes them:

* **Multiple choice** (ARC, HellaSwag, PIQA, …): each choice is a continuation
  of a context, scored by the summed log-probability of its tokens given the
  context. `acc` counts the items whose highest-scoring choice is the answer;
  `acc_norm` divides each score by the continuation's length in characters
  first. Tokenized as the harness does: `whole = encode (context ++ choice)`,
  `ctx = encode context`, and the continuation is `whole` after its first
  `|ctx|` tokens.
* **Bits per byte** of a text: the negative log-likelihood of every token after
  the first, in bits, divided by the text's UTF-8 length. Unlike perplexity it
  does not depend on the tokenizer.

The context runs through the model once: `Decode.prefill` leaves a KV cache,
and each choice continues from it (`Cache.step` on the continuation tokens), so
a choice costs only its own tokens. Items are scored in parallel, one task each.

Checked against SmolLM2-135M in PyTorch (`lmproof-eval`).

Core Lean only.
-/

namespace LMProof.Eval

open LMProof.Model LMProof.Decode
open Lean (Json)

/-- One multiple-choice question. -/
structure Item where
  id : String
  context : String
  choices : Array String
  /-- The index of the right choice. -/
  answer : Nat
  deriving Repr, Inhabited

def Item.ofJson (j : Json) : Except String Item := do
  let str (k : String) := j.getObjValAs? String k
  return { id := ← str "id", context := ← str "context",
           choices := ← j.getObjValAs? (Array String) "choices",
           answer := ← j.getObjValAs? Nat "answer" }

/-- One item per line of a JSON Lines file. -/
def loadItems (path : System.FilePath) : IO (Array Item) := do
  let lines := (← IO.FS.readFile path).splitOn "\n" |>.filter (· ≠ "")
  lines.toArray.mapM fun l =>
    match Json.parse l >>= Item.ofJson with
    | .ok it => pure it
    | .error e => throw (IO.userError s!"{path}: {e}")

/-- `log softmax(l)[t]`, by a stable log-sum-exp. -/
def logProb (l : FloatArray) (t : Nat) : Float := Id.run do
  let mut mx := -1.0e300
  for x in l do if x > mx then mx := x
  let mut z := 0.0
  for x in l do z := z + Float.exp (x - mx)
  return l[t]! - mx - Float.log z

/-- The summed log-probability of `cont`, continuing from `cache`, whose last
step gave the logits `last`. -/
def continuation (c : Config) (ps : Params) (cache : Cache) (last : FloatArray)
    (cont : Array Nat) : Float := Id.run do
  let mut ll := 0.0
  let mut cache := cache
  let mut last := last
  for k in [0:cont.size] do
    ll := ll + logProb last cont[k]!
    if k + 1 < cont.size then
      let (l, cache') := cache.step c ps cont[k]!
      last := l
      cache := cache'
  return ll

/-- The cache and last logits after `ids` (which must not be empty). -/
def afterIds (c : Config) (ps : Params) (ids : Array Nat) : Cache × FloatArray :=
  let (rows, cache) := prefill c ps ids
  (cache, rows.back?.getD .empty)

/-- Each choice's summed log-probability given the context. -/
def scoreItem (c : Config) (ps : Params) (tok : HfTokenizer.Tokenizer) (it : Item) :
    Except String (Array Float) := do
  let some ctx := tok.encode it.context | throw s!"{it.id}: context does not encode"
  if ctx.isEmpty then throw s!"{it.id}: empty context"
  let ctx := ctx.toArray
  let shared := afterIds c ps ctx
  it.choices.mapM fun ch => do
    let some whole := tok.encode (it.context ++ ch) | throw s!"{it.id}: choice does not encode"
    let whole := whole.toArray
    let head := whole.extract 0 ctx.size
    -- Usually the context's tokens start the whole; if a merge crosses the
    -- boundary they do not, and the head is run on its own.
    let (cache, last) := if head == ctx then shared else afterIds c ps head
    return continuation c ps cache last (whole.extract ctx.size whole.size)

/-- The index of the largest entry, the first on ties (as `numpy.argmax`). -/
def argmaxF (xs : Array Float) : Nat := Id.run do
  let mut best := 0
  for i in [1:xs.size] do
    if xs[i]! > xs[best]! then best := i
  return best

/-- Whether an item is answered right, by raw and by length-normalised score. -/
def judge (it : Item) (ll : Array Float) : Bool × Bool :=
  let norm := (ll.zip it.choices).map fun (s, ch) => s / ch.length.toFloat
  (argmaxF ll == it.answer, argmaxF norm == it.answer)

structure Result where
  /-- Every choice's log-likelihood, item by item. -/
  loglik : Array (Array Float)
  acc : Float
  accNorm : Float

/-- Score every item, one task per item. -/
def run (c : Config) (ps : Params) (tok : HfTokenizer.Tokenizer) (items : Array Item) :
    IO Result := do
  let tasks := items.map fun it => Task.spawn fun _ => scoreItem c ps tok it
  let mut lls := #[]
  let mut acc := 0
  let mut accNorm := 0
  for (it, t) in items.zip tasks do
    match t.get with
    | .ok ll =>
      lls := lls.push ll
      let (a, b) := judge it ll
      if a then acc := acc + 1
      if b then accNorm := accNorm + 1
    | .error e => throw (IO.userError e)
  let n := (max 1 items.size).toFloat
  return { loglik := lls, acc := acc.toFloat / n, accNorm := accNorm.toFloat / n }

/-- The negative log-likelihood, in nats, of every token of `ids` after the
first. -/
def nll (c : Config) (ps : Params) (ids : Array Nat) : Float := Id.run do
  let (rows, _) := prefill c ps ids
  let mut s := 0.0
  for k in [1:ids.size] do
    s := s - logProb rows[k - 1]! ids[k]!
  return s

/-- Bits per byte of a text: `nll / (ln 2 · bytes)`. -/
def bitsPerByte (c : Config) (ps : Params) (tok : HfTokenizer.Tokenizer) (text : String) :
    Except String (Float × Float) := do
  let some ids := tok.encode text | throw "text does not encode"
  let n := nll c ps ids.toArray
  return (n, n / (Float.log 2 * text.utf8ByteSize.toFloat))

end LMProof.Eval
